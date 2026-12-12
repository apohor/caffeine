package coachsvc

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/apohor/caffeine/internal/ai"
	"github.com/apohor/caffeine/internal/appstore"
)

// fakeVerifier treats a "JWS" as base64 JSON, so tests need no signing chain (the appstore package tests the real one).
type fakeVerifier struct{}

func (fakeVerifier) Verify(compact string, out any) error {
	if strings.HasPrefix(compact, "bad") {
		return errors.New("bad signature")
	}
	b, err := base64.RawURLEncoding.DecodeString(compact)
	if err != nil {
		return err
	}
	return json.Unmarshal(b, out)
}

func jws(t *testing.T, v any) string {
	t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return base64.RawURLEncoding.EncodeToString(b)
}

type stubProvider struct {
	calls atomic.Int32
	reply string
	err   error
}

func (p *stubProvider) Name() string { return "test:stub" }
func (p *stubProvider) Complete(context.Context, string, string) (string, ai.TokenUsage, error) {
	p.calls.Add(1)
	return p.reply, ai.TokenUsage{InputTokens: 100, OutputTokens: 20}, p.err
}

var now = time.Date(2026, 12, 11, 12, 0, 0, 0, time.UTC)

const bundle = "dev.apohor.caffeine"

func newServer(t *testing.T, p ai.Provider) *Server {
	t.Helper()
	q, err := OpenQuota(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { q.Close() })
	s, err := New(Config{
		Verifier:     fakeVerifier{},
		Policy:       appstore.Policy{BundleID: bundle, Environment: appstore.EnvSandbox, Products: map[string]bool{"pro.monthly": true}},
		Analyzer:     ai.NewAnalyzer(p),
		Coach:        ai.NewCoach(p),
		Quota:        q,
		FreePerMonth: 2,
		ProPerDay:    3,
		Now:          func() time.Time { return now },
	})
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func appTx(t *testing.T, id string) string {
	return jws(t, appstore.AppTransactionInfo{AppTransactionID: id, BundleID: bundle, ReceiptType: "Sandbox"})
}

func proTx(t *testing.T, expires time.Time) string {
	return jws(t, appstore.TransactionInfo{OriginalTransactionID: "orig-1", TransactionID: "t-1", BundleID: bundle,
		ProductID: "pro.monthly", Type: "Auto-Renewable Subscription", Environment: "Sandbox", ExpiresDate: expires.UnixMilli()})
}

func scaleShot(id string) Shot {
	var ss []Sample
	w := 0.0
	for i := range 40 {
		f := 0.0
		if i > 6 {
			f = 1.8
			w += 1.35
		}
		ss = append(ss, Sample{T: float64(i) * 0.75, W: w, F: &f})
	}
	return Shot{ID: id, Name: "Morning", Source: "bookoo", Taste: "sour", DoseGrams: 18, Samples: ss}
}

func post(t *testing.T, s *Server, path string, body any) (*httptest.ResponseRecorder, map[string]any) {
	t.Helper()
	b, _ := json.Marshal(body)
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, path, bytes.NewReader(b)))
	var out map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &out)
	return rec, out
}

func TestFreeTierCountsPerMonthAndRetriesAreFree(t *testing.T) {
	p := &stubProvider{reply: "RATING: 6/10 ok\n\nFast."}
	s := newServer(t, p)
	proof := Proof{AppTransaction: appTx(t, "A")}

	for i, id := range []string{"s1", "s1", "s2"} {
		rec, out := post(t, s, "/v1/analyze", AnalyzeRequest{Proof: proof, Shot: scaleShot(id)})
		if rec.Code != http.StatusOK {
			t.Fatalf("call %d: %d %s", i, rec.Code, rec.Body)
		}
		if out["analysis"] == nil {
			t.Fatalf("call %d: no analysis", i)
		}
	}
	rec, out := post(t, s, "/v1/analyze", AnalyzeRequest{Proof: proof, Shot: scaleShot("s3")})
	if rec.Code != http.StatusPaymentRequired || out["reason"] != "free_used" {
		t.Fatalf("want 402 free_used, got %d %v", rec.Code, out)
	}
	// Another install has its own allowance.
	rec, _ = post(t, s, "/v1/analyze", AnalyzeRequest{Proof: Proof{AppTransaction: appTx(t, "B")}, Shot: scaleShot("s3")})
	if rec.Code != http.StatusOK {
		t.Fatalf("other install: %d", rec.Code)
	}
}

func TestCoachNeedsPro(t *testing.T) {
	p := &stubProvider{reply: `{"change":"Grind finer","rationale":"Ran 20 s.","confidence":"medium"}`}
	s := newServer(t, p)
	rec, out := post(t, s, "/v1/coach", CoachRequest{Proof: Proof{AppTransaction: appTx(t, "A")}, Shot: scaleShot("s1")})
	if rec.Code != http.StatusPaymentRequired || out["reason"] != "pro_required" {
		t.Fatalf("want 402 pro_required, got %d %v", rec.Code, out)
	}
	// An expired subscription is still free tier.
	rec, _ = post(t, s, "/v1/coach", CoachRequest{Proof: Proof{AppTransaction: appTx(t, "A"), Transaction: proTx(t, now.Add(-time.Hour))}, Shot: scaleShot("s1")})
	if rec.Code != http.StatusPaymentRequired {
		t.Fatalf("expired sub: %d", rec.Code)
	}
	rec, out = post(t, s, "/v1/coach", CoachRequest{Proof: Proof{AppTransaction: appTx(t, "A"), Transaction: proTx(t, now.Add(time.Hour))}, Shot: scaleShot("s1")})
	if rec.Code != http.StatusOK || out["suggestion"] == nil {
		t.Fatalf("pro coach: %d %s", rec.Code, rec.Body)
	}
	if q := out["quota"].(map[string]any); q["pro"] != true || q["pro_left_today"].(float64) != 2 {
		t.Fatalf("quota after one pro call: %v", q)
	}
}

func TestProDailyCapAndRefundOnFailure(t *testing.T) {
	p := &stubProvider{reply: "RATING: 6/10 ok\n\nFast."}
	s := newServer(t, p)
	proof := Proof{AppTransaction: appTx(t, "A"), Transaction: proTx(t, now.Add(24*time.Hour))}

	p.err = errors.New("boom")
	rec, _ := post(t, s, "/v1/analyze", AnalyzeRequest{Proof: proof, Shot: scaleShot("x")})
	if rec.Code != http.StatusBadGateway {
		t.Fatalf("model failure: %d", rec.Code)
	}
	p.err = nil
	for _, id := range []string{"a", "b", "c"} {
		if rec, _ := post(t, s, "/v1/analyze", AnalyzeRequest{Proof: proof, Shot: scaleShot(id)}); rec.Code != http.StatusOK {
			t.Fatalf("%s: %d", id, rec.Code)
		}
	}
	rec, out := post(t, s, "/v1/analyze", AnalyzeRequest{Proof: proof, Shot: scaleShot("d")})
	if rec.Code != http.StatusPaymentRequired || out["reason"] != "pro_daily_cap" {
		t.Fatalf("want daily cap, got %d %v", rec.Code, out)
	}
}

func TestRejectsBadProofAndBadShots(t *testing.T) {
	s := newServer(t, &stubProvider{})
	if rec, _ := post(t, s, "/v1/status", Proof{AppTransaction: "bad"}); rec.Code != http.StatusUnauthorized {
		t.Fatalf("bad sig: %d", rec.Code)
	}
	wrongBundle := jws(t, appstore.AppTransactionInfo{AppTransactionID: "A", BundleID: "other.app", ReceiptType: "Sandbox"})
	if rec, _ := post(t, s, "/v1/status", Proof{AppTransaction: wrongBundle}); rec.Code != http.StatusUnauthorized {
		t.Fatalf("wrong bundle: %d", rec.Code)
	}
	shot := scaleShot("s")
	shot.Samples = shot.Samples[:1]
	if rec, _ := post(t, s, "/v1/analyze", AnalyzeRequest{Proof: Proof{AppTransaction: appTx(t, "A")}, Shot: shot}); rec.Code != http.StatusBadRequest {
		t.Fatalf("short shot: %d", rec.Code)
	}
	rec, out := post(t, s, "/v1/status", Proof{AppTransaction: appTx(t, "A")})
	if rec.Code != http.StatusOK || out["free_left"].(float64) != 2 || out["pro"] != false {
		t.Fatalf("status: %d %v", rec.Code, out)
	}
}

func TestScaleSourceDropsPressureAndProfile(t *testing.T) {
	sh := scaleShot("s")
	p := 9.0
	sh.Samples[10].P = &p
	sh.Profile = json.RawMessage(`{"name":"x"}`)
	in, err := sh.toInput()
	if err != nil {
		t.Fatal(err)
	}
	if !in.IsScale() || in.Profile != nil || bytes.Contains(in.Samples, []byte(`"pressure":9`)) {
		t.Fatalf("scale shot kept machine data: %+v", in)
	}
	sh.Source = "meticulous"
	in, _ = sh.toInput()
	if in.IsScale() || in.Profile == nil {
		t.Fatalf("machine shot lost its profile")
	}
}

func proReq(t *testing.T) Proof {
	return Proof{AppTransaction: appTx(t, "A"), Transaction: proTx(t, now.Add(time.Hour))}
}

func newFullServer(t *testing.T, p ai.Provider) *Server {
	t.Helper()
	q, err := OpenQuota(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { q.Close() })
	s, err := New(Config{
		Verifier:   fakeVerifier{},
		Policy:     appstore.Policy{BundleID: bundle, Environment: appstore.EnvSandbox, Products: map[string]bool{"pro.monthly": true}},
		Analyzer:   ai.NewAnalyzer(p),
		Coach:      ai.NewCoach(p),
		Comparator: ai.NewComparator(p),
		Namer:      ai.NewNamer(p),
		BeanText:   ai.NewBeanTextReader(p),
		Quota:      q, FreePerMonth: 2, ProPerDay: 3,
		Now: func() time.Time { return now },
	})
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func TestNewEndpointsNeedPro(t *testing.T) {
	s := newFullServer(t, &stubProvider{reply: "x"})
	free := Proof{AppTransaction: appTx(t, "A")}
	for path, body := range map[string]any{
		"/v1/compare":      CompareRequest{Proof: free, A: scaleShot("a"), B: scaleShot("b")},
		"/v1/profile-name": ProfileNameRequest{Proof: free, Profile: json.RawMessage(`{"name":"x"}`)},
		"/v1/bean-text":    BeanTextRequest{Proof: free, Text: "ONYX Monarch"},
	} {
		rec, out := post(t, s, path, body)
		if rec.Code != http.StatusPaymentRequired || out["reason"] != "pro_required" {
			t.Errorf("%s: want 402 pro_required, got %d %v", path, rec.Code, out)
		}
	}
	rec, _ := post(t, s, "/v1/compare", CompareRequest{Proof: Proof{AppTransaction: "bad"}, A: scaleShot("a"), B: scaleShot("b")})
	if rec.Code != http.StatusUnauthorized {
		t.Errorf("bad proof: %d", rec.Code)
	}
}

func TestCompareProfileNameAndBeanText(t *testing.T) {
	p := &stubProvider{reply: "## Headline\nB ran longer."}
	s := newFullServer(t, p)
	rec, out := post(t, s, "/v1/compare", CompareRequest{Proof: proReq(t), A: scaleShot("a"), B: scaleShot("b")})
	cmp, _ := out["comparison"].(map[string]any)
	if rec.Code != http.StatusOK || cmp == nil || !strings.Contains(cmp["markdown"].(string), "Headline") {
		t.Fatalf("compare: %d %s", rec.Code, rec.Body)
	}
	// The same pair the other way round is not charged again.
	rec, _ = post(t, s, "/v1/compare", CompareRequest{Proof: proReq(t), A: scaleShot("b"), B: scaleShot("a")})
	if rec.Code != http.StatusOK {
		t.Fatalf("swapped pair: %d", rec.Code)
	}
	_, st := post(t, s, "/v1/status", proReq(t))
	if st["pro_left_today"].(float64) != 2 {
		t.Fatalf("one charge expected, status %v", st)
	}
	// The same shot twice, or a bad shot, is refused before any charge.
	rec, _ = post(t, s, "/v1/compare", CompareRequest{Proof: proReq(t), A: scaleShot("a"), B: scaleShot("a")})
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("same shot: %d", rec.Code)
	}

	p.reply = `{"name":"Steady 9-Bar Ramp","reason":"Holds 9 bar."}`
	rec, out = post(t, s, "/v1/profile-name", ProfileNameRequest{Proof: proReq(t), Profile: json.RawMessage(`{"name":"p1"}`), CurrentName: "p1"})
	sug, _ := out["suggestion"].(map[string]any)
	if rec.Code != http.StatusOK || sug["name"] != "Steady 9-Bar Ramp" {
		t.Fatalf("profile-name: %d %s", rec.Code, rec.Body)
	}
	rec, _ = post(t, s, "/v1/profile-name", ProfileNameRequest{Proof: proReq(t), Profile: json.RawMessage(`not json`)})
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("bad profile: %d", rec.Code)
	}

	p.reply = "```json\n" + `{"name":"Monarch","roaster":"Onyx","origin":"Colombia","roast_date":"2026-12-01","confidence":1.7}` + "\n```"
	rec, out = post(t, s, "/v1/bean-text", BeanTextRequest{Proof: proReq(t), Text: "ONYX\nMonarch\nColombia"})
	bean, _ := out["bean"].(map[string]any)
	if rec.Code != http.StatusOK || bean["roaster"] != "Onyx" || bean["confidence"].(float64) != 1 {
		t.Fatalf("bean-text: %d %s", rec.Code, rec.Body)
	}
	rec, _ = post(t, s, "/v1/bean-text", BeanTextRequest{Proof: proReq(t), Text: "   "})
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("empty text: %d", rec.Code)
	}
}

func TestNewEndpointsRefundOnModelFailureAndAbsentHelper(t *testing.T) {
	p := &stubProvider{err: errors.New("boom")}
	s := newFullServer(t, p)
	rec, _ := post(t, s, "/v1/bean-text", BeanTextRequest{Proof: proReq(t), Text: "x"})
	if rec.Code != http.StatusBadGateway {
		t.Fatalf("model failure: %d", rec.Code)
	}
	_, st := post(t, s, "/v1/status", proReq(t))
	if st["pro_left_today"].(float64) != 3 {
		t.Fatalf("failed call must be refunded: %v", st)
	}
	// A server built without the helpers answers 501 and charges nothing.
	plain := newServer(t, &stubProvider{reply: "x"})
	rec, _ = post(t, plain, "/v1/compare", CompareRequest{Proof: proReq(t), A: scaleShot("a"), B: scaleShot("b")})
	if rec.Code != http.StatusNotImplemented {
		t.Fatalf("absent helper: %d", rec.Code)
	}
}

func TestNewEndpointsValidateBeforeChargeAndRefundFailures(t *testing.T) {
	left := func(s *Server) float64 {
		_, st := post(t, s, "/v1/status", proReq(t))
		return st["pro_left_today"].(float64)
	}
	s := newFullServer(t, &stubProvider{reply: "x"})
	big := strings.Repeat("あ", MaxBeanText+1)
	huge := json.RawMessage(`"` + strings.Repeat("a", MaxProfileSize) + `"`)
	for name, c := range map[string]struct {
		path string
		body any
	}{
		"text over limit":    {"/v1/bean-text", BeanTextRequest{Proof: proReq(t), Text: big}},
		"profile over limit": {"/v1/profile-name", ProfileNameRequest{Proof: proReq(t), Profile: huge}},
		"empty profile":      {"/v1/profile-name", ProfileNameRequest{Proof: proReq(t)}},
		"bad shot":           {"/v1/compare", CompareRequest{Proof: proReq(t), A: Shot{ID: "a"}, B: scaleShot("b")}},
	} {
		if rec, _ := post(t, s, c.path, c.body); rec.Code != http.StatusBadRequest {
			t.Errorf("%s: want 400, got %d", name, rec.Code)
		}
	}
	// Exactly the limit, counted in characters not bytes, is accepted.
	ok := strings.Repeat("あ", MaxBeanText)
	if rec, _ := post(t, newFullServer(t, &stubProvider{reply: `{"name":"n"}`}), "/v1/bean-text", BeanTextRequest{Proof: proReq(t), Text: ok}); rec.Code != http.StatusOK {
		t.Errorf("limit text: %d", rec.Code)
	}
	if n := left(s); n != 3 {
		t.Errorf("validation failures must not be charged: %v left", n)
	}

	failing := newFullServer(t, &stubProvider{err: errors.New("boom")})
	for path, body := range map[string]any{
		"/v1/compare":      CompareRequest{Proof: proReq(t), A: scaleShot("a"), B: scaleShot("b")},
		"/v1/profile-name": ProfileNameRequest{Proof: proReq(t), Profile: json.RawMessage(`{"name":"x"}`)},
	} {
		if rec, _ := post(t, failing, path, body); rec.Code != http.StatusBadGateway {
			t.Errorf("%s: model failure gave %d", path, rec.Code)
		}
	}
	if n := left(failing); n != 3 {
		t.Errorf("model failures must be refunded: %v left", n)
	}

	plain := newServer(t, &stubProvider{reply: "x"})
	for path, body := range map[string]any{
		"/v1/profile-name": ProfileNameRequest{Proof: proReq(t), Profile: json.RawMessage(`{"name":"x"}`)},
		"/v1/bean-text":    BeanTextRequest{Proof: proReq(t), Text: "x"},
	} {
		if rec, _ := post(t, plain, path, body); rec.Code != http.StatusNotImplemented {
			t.Errorf("%s: want 501, got %d", path, rec.Code)
		}
	}
	if n := left(plain); n != 3 {
		t.Errorf("501 must not charge: %v left", n)
	}
}

// caffeine#8: a resend of a charged request is free three times, then costs allowance like a new call, so model calls stay bounded.
func TestResendsPastTheFreeOnesAreCharged(t *testing.T) {
	p := &stubProvider{reply: `{"name":"Monarch","confidence":0.9}`}
	s := newFullServer(t, p)
	req := BeanTextRequest{Proof: proReq(t), Text: "ONYX Monarch Colombia"}
	for i := 0; i <= MaxRepeats; i++ {
		if rec, _ := post(t, s, "/v1/bean-text", req); rec.Code != http.StatusOK {
			t.Fatalf("call %d: %d", i+1, rec.Code)
		}
	}
	_, st := post(t, s, "/v1/status", proReq(t))
	left := st["pro_left_today"].(float64)
	if rec, _ := post(t, s, "/v1/bean-text", req); rec.Code != http.StatusOK {
		t.Fatalf("charged resend: %d", rec.Code)
	}
	_, st = post(t, s, "/v1/status", proReq(t))
	if st["pro_left_today"].(float64) != left-1 {
		t.Fatalf("a resend past the free ones must cost one call: left %v -> %v", left, st["pro_left_today"])
	}
}

// The free tier: "Analyze again" on one shot ends in free_used, never in more model calls than the allowance pays for.
func TestFreeTierResendsAreBoundedByTheMonth(t *testing.T) {
	p := &stubProvider{reply: "## Headline\nok"}
	s := newServer(t, p)
	req := AnalyzeRequest{Proof: Proof{AppTransaction: appTx(t, "free-app")}, Shot: scaleShot("same")}
	var calls int
	for ; calls < 50; calls++ {
		rec, out := post(t, s, "/v1/analyze", req)
		if rec.Code == http.StatusPaymentRequired {
			if out["reason"] != "free_used" {
				t.Fatalf("reason = %v", out["reason"])
			}
			break
		}
		if rec.Code != http.StatusOK {
			t.Fatalf("call %d: %d %s", calls+1, rec.Code, rec.Body)
		}
	}
	// The test server allows 2 free analyses a month: 1 charge + 3 free resends + 1 charged resend = 5 model calls, then 402.
	if got := p.calls.Load(); got != 5 {
		t.Fatalf("model calls = %d for one shot, want 5", got)
	}
}
