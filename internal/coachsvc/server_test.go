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
