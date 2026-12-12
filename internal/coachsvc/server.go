// Package coachsvc is the hosted AI shot coach for the Caffeine iPhone app.
//
// The app has no accounts. Each request carries Apple-signed proof instead: the app's AppTransaction (who the free tier counts) and,
// for Pro, the current subscription transaction. The service checks both against Apple's root certificate offline, counts calls in
// a small SQLite table and runs the same internal/ai analyzer and coach that the self-hosted server uses.
package coachsvc

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/apohor/caffeine/internal/ai"
	"github.com/apohor/caffeine/internal/appstore"
)

// JWSVerifier checks an Apple-signed JWS and decodes its payload into out. *appstore.Verifier is the real one.
type JWSVerifier interface {
	Verify(compact string, out any) error
}

// Config wires a Server.
type Config struct {
	Verifier JWSVerifier
	Policy   appstore.Policy
	Analyzer *ai.Analyzer
	Coach    *ai.Coach
	// Comparator, Namer and BeanText are optional: an endpoint whose helper is nil answers 501.
	Comparator *ai.Comparator
	Namer      *ai.Namer
	BeanText   *ai.BeanTextReader
	Quota      *Quota
	// FreePerMonth is how many analyses an app install gets each month without Pro. 0 turns the free tier off.
	FreePerMonth int
	// ProPerDay is the fair-use cap on AI calls per subscriber per day.
	ProPerDay int
	// Usage, when set, records token counts per call (no shot data).
	Usage *ai.Recorder
	Log   *slog.Logger
	Now   func() time.Time
}

// Server serves the coach API.
type Server struct {
	cfg Config
	mux *http.ServeMux
}

// New builds a Server. Analyzer, Coach, Quota and Verifier are required.
func New(cfg Config) (*Server, error) {
	if cfg.Verifier == nil || cfg.Analyzer == nil || cfg.Coach == nil || cfg.Quota == nil {
		return nil, errors.New("coachsvc: verifier, analyzer, coach and quota are required")
	}
	if cfg.ProPerDay <= 0 {
		cfg.ProPerDay = 40
	}
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	if cfg.Log == nil {
		cfg.Log = slog.Default()
	}
	s := &Server{cfg: cfg, mux: http.NewServeMux()}
	s.mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("ok")) }) //nolint:errcheck
	s.mux.HandleFunc("POST /v1/status", s.handleStatus)
	s.mux.HandleFunc("POST /v1/analyze", s.handleAnalyze)
	s.mux.HandleFunc("POST /v1/coach", s.handleCoach)
	s.mux.HandleFunc("POST /v1/compare", s.handleCompare)
	s.mux.HandleFunc("POST /v1/profile-name", s.handleProfileName)
	s.mux.HandleFunc("POST /v1/bean-text", s.handleBeanText)
	return s, nil
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) { s.mux.ServeHTTP(w, r) }

// QuotaState tells the app what is left, so it can show it before the user taps.
type QuotaState struct {
	Pro          bool       `json:"pro"`
	ProUntil     *time.Time `json:"pro_until,omitempty"`
	FreePerMonth int        `json:"free_per_month"`
	FreeLeft     int        `json:"free_left"`
	ProLeftToday int        `json:"pro_left_today,omitempty"`
}

// caller is who a request counts against, after its proof checks out.
type caller struct {
	pro      bool
	proUntil time.Time
	appKey   string // free tier
	subKey   string // Pro
}

const (
	featAnalyze = "analyze"
	featCoach   = "coach"
	featCompare = "compare"
	featName    = "profile-name"
	featBean    = "bean-text"
)

// identify checks the request's proof. A missing or bad subscription transaction is not an error: the caller is then free tier.
func (s *Server) identify(p Proof) (caller, error) {
	if p.AppTransaction == "" {
		return caller{}, appstore.ErrRejected
	}
	var app appstore.AppTransactionInfo
	if err := s.cfg.Verifier.Verify(p.AppTransaction, &app); err != nil {
		return caller{}, err
	}
	key, err := s.cfg.Policy.CheckApp(app)
	if err != nil {
		return caller{}, err
	}
	c := caller{appKey: key}
	if p.Transaction == "" {
		return c, nil
	}
	var t appstore.TransactionInfo
	if err := s.cfg.Verifier.Verify(p.Transaction, &t); err != nil {
		s.cfg.Log.Info("coach: subscription transaction rejected", "err", err)
		return c, nil
	}
	orig, end, err := s.cfg.Policy.CheckPro(t, s.cfg.Now())
	if err != nil {
		s.cfg.Log.Info("coach: subscription not active", "err", err)
		return c, nil
	}
	c.pro, c.proUntil, c.subKey = true, end, "sub:"+orig
	return c, nil
}

func (s *Server) state(ctx context.Context, c caller) (QuotaState, error) {
	now := s.cfg.Now()
	st := QuotaState{FreePerMonth: s.cfg.FreePerMonth}
	used, err := s.cfg.Quota.Used(ctx, c.appKey, Window(now, false))
	if err != nil {
		return st, err
	}
	st.FreeLeft = max(0, s.cfg.FreePerMonth-used)
	if c.pro {
		st.Pro = true
		until := c.proUntil.UTC()
		st.ProUntil = &until
		used, err := s.cfg.Quota.Used(ctx, c.subKey, Window(now, true))
		if err != nil {
			return st, err
		}
		st.ProLeftToday = max(0, s.cfg.ProPerDay-used)
	}
	return st, nil
}

// reserve charges one call to the right allowance. Pro callers use the daily fair-use cap; others the monthly free tier, which
// only covers analysis.
func (s *Server) reserve(ctx context.Context, c caller, feature, shotID string) (func(), string, error) {
	now := s.cfg.Now()
	if c.pro {
		refund, err := s.cfg.Quota.Reserve(ctx, c.subKey, Window(now, true), feature, shotID, s.cfg.ProPerDay, now)
		if errors.Is(err, ErrQuotaUsed) {
			return nil, "pro_daily_cap", err
		}
		return refund, "", err
	}
	if feature != featAnalyze || s.cfg.FreePerMonth <= 0 {
		return nil, "pro_required", ErrQuotaUsed
	}
	refund, err := s.cfg.Quota.Reserve(ctx, c.appKey, Window(now, false), feature, shotID, s.cfg.FreePerMonth, now)
	if errors.Is(err, ErrQuotaUsed) {
		return nil, "free_used", err
	}
	return refund, "", err
}

func (s *Server) handleStatus(w http.ResponseWriter, r *http.Request) {
	var req Proof
	if !s.decode(w, r, &req) {
		return
	}
	c, err := s.identify(req)
	if err != nil {
		s.unauthorized(w, err)
		return
	}
	st, err := s.state(r.Context(), c)
	if err != nil {
		s.fail(w, http.StatusInternalServerError, "internal", err)
		return
	}
	writeJSON(w, http.StatusOK, st)
}

func (s *Server) handleAnalyze(w http.ResponseWriter, r *http.Request) {
	var req AnalyzeRequest
	if !s.decode(w, r, &req) {
		return
	}
	c, err := s.identify(req.Proof)
	if err != nil {
		s.unauthorized(w, err)
		return
	}
	in, err := req.Shot.toInput()
	if err != nil {
		s.fail(w, http.StatusBadRequest, "bad_shot", err)
		return
	}
	refund, reason, err := s.reserve(r.Context(), c, featAnalyze, req.Shot.ID)
	if err != nil {
		s.quotaError(w, r, c, reason, err)
		return
	}
	res, err := s.cfg.Analyzer.Analyze(r.Context(), in)
	s.record(r.Context(), s.cfg.Analyzer.ModelName(), featAnalyze, usageOf(res), err)
	if err != nil {
		refund()
		s.modelError(w, err)
		return
	}
	st, _ := s.state(r.Context(), c)
	writeJSON(w, http.StatusOK, map[string]any{"analysis": res, "quota": st})
}

func (s *Server) handleCoach(w http.ResponseWriter, r *http.Request) {
	var req CoachRequest
	if !s.decode(w, r, &req) {
		return
	}
	c, err := s.identify(req.Proof)
	if err != nil {
		s.unauthorized(w, err)
		return
	}
	in, err := req.Shot.toInput()
	if err != nil || len(req.Siblings) > MaxSiblings {
		s.fail(w, http.StatusBadRequest, "bad_shot", errBadShot)
		return
	}
	refund, reason, err := s.reserve(r.Context(), c, featCoach, req.Shot.ID)
	if err != nil {
		s.quotaError(w, r, c, reason, err)
		return
	}
	for i := range req.Siblings {
		req.Siblings[i].Name = clip(req.Siblings[i].Name)
		req.Siblings[i].Note = clip(req.Siblings[i].Note)
	}
	sug, err := s.cfg.Coach.Suggest(r.Context(), ai.CoachInput{Shot: in, ShotRating: req.Shot.Rating, ShotNote: clip(req.Shot.Note), Siblings: req.Siblings})
	var u ai.CallUsage
	if sug != nil {
		u = sug.Usage
	}
	s.record(r.Context(), s.cfg.Coach.ModelName(), featCoach, u, err)
	if err != nil {
		refund()
		s.modelError(w, err)
		return
	}
	st, _ := s.state(r.Context(), c)
	writeJSON(w, http.StatusOK, map[string]any{"suggestion": sug, "quota": st})
}

// pro runs the shared steps of a Pro-only call: check the proof, then charge the daily allowance. ok is false when it already answered.
func (s *Server) pro(w http.ResponseWriter, r *http.Request, p Proof, feature, key string) (c caller, refund func(), ok bool) {
	c, err := s.identify(p)
	if err != nil {
		s.unauthorized(w, err)
		return c, nil, false
	}
	refund, reason, err := s.reserve(r.Context(), c, feature, key)
	if err != nil {
		s.quotaError(w, r, c, reason, err)
		return c, nil, false
	}
	return c, refund, true
}

func notAvailable(w http.ResponseWriter) {
	writeJSON(w, http.StatusNotImplemented, map[string]string{"error": "not_available"})
}

func (s *Server) handleCompare(w http.ResponseWriter, r *http.Request) {
	var req CompareRequest
	if !s.decode(w, r, &req) {
		return
	}
	if s.cfg.Comparator == nil {
		notAvailable(w)
		return
	}
	a, errA := req.A.toInput()
	b, errB := req.B.toInput()
	if errA != nil || errB != nil || req.A.ID == req.B.ID {
		s.fail(w, http.StatusBadRequest, "bad_shot", errBadShot)
		return
	}
	// The pair is one charge whichever way round it is asked.
	ids := []string{req.A.ID, req.B.ID}
	if ids[0] > ids[1] {
		ids[0], ids[1] = ids[1], ids[0]
	}
	c, refund, ok := s.pro(w, r, req.Proof, featCompare, ids[0]+"\x00"+ids[1])
	if !ok {
		return
	}
	res, err := s.cfg.Comparator.Compare(r.Context(), ai.CompareInput{A: a, B: b, ARating: req.A.Rating, BRating: req.B.Rating,
		ANote: clip(req.A.Note), BNote: clip(req.B.Note)})
	var u ai.CallUsage
	if res != nil {
		u = res.Usage
	}
	s.record(r.Context(), s.cfg.Comparator.ModelName(), featCompare, u, err)
	if err != nil {
		refund()
		s.modelError(w, err)
		return
	}
	st, _ := s.state(r.Context(), c)
	writeJSON(w, http.StatusOK, map[string]any{"comparison": res, "quota": st})
}

func (s *Server) handleProfileName(w http.ResponseWriter, r *http.Request) {
	var req ProfileNameRequest
	if !s.decode(w, r, &req) {
		return
	}
	if s.cfg.Namer == nil {
		notAvailable(w)
		return
	}
	if len(req.Profile) == 0 || string(req.Profile) == "null" || len(req.Profile) > MaxProfileSize || !json.Valid(req.Profile) {
		s.fail(w, http.StatusBadRequest, "bad_profile", errBadShot)
		return
	}
	c, refund, ok := s.pro(w, r, req.Proof, featName, string(req.Profile))
	if !ok {
		return
	}
	res, err := s.cfg.Namer.Suggest(r.Context(), ai.ProfileNameInput{Profile: req.Profile, CurrentName: clip(req.CurrentName)})
	var u ai.CallUsage
	if res != nil {
		u = res.Usage
	}
	s.record(r.Context(), s.cfg.Namer.ModelName(), featName, u, err)
	if err != nil {
		refund()
		s.modelError(w, err)
		return
	}
	st, _ := s.state(r.Context(), c)
	writeJSON(w, http.StatusOK, map[string]any{"suggestion": res, "quota": st})
}

func (s *Server) handleBeanText(w http.ResponseWriter, r *http.Request) {
	var req BeanTextRequest
	if !s.decode(w, r, &req) {
		return
	}
	if s.cfg.BeanText == nil {
		notAvailable(w)
		return
	}
	text := strings.TrimSpace(req.Text)
	if text == "" || utf8.RuneCountInString(text) > MaxBeanText {
		s.fail(w, http.StatusBadRequest, "bad_text", errBadShot)
		return
	}
	c, refund, ok := s.pro(w, r, req.Proof, featBean, text)
	if !ok {
		return
	}
	res, err := s.cfg.BeanText.Read(r.Context(), text)
	var u ai.CallUsage
	if res != nil {
		u = res.Usage
	}
	s.record(r.Context(), s.cfg.BeanText.ModelName(), featBean, u, err)
	if err != nil {
		refund()
		s.modelError(w, err)
		return
	}
	st, _ := s.state(r.Context(), c)
	writeJSON(w, http.StatusOK, map[string]any{"bean": res.Bean, "model": res.Model, "quota": st})
}

func usageOf(a *ai.Analysis) ai.CallUsage {
	if a == nil {
		return ai.CallUsage{}
	}
	return a.Usage
}

func (s *Server) record(ctx context.Context, model, feature string, u ai.CallUsage, err error) {
	if s.cfg.Usage == nil {
		return
	}
	provider, m := ai.SplitModelName(model)
	rec := ai.Record{Time: s.cfg.Now(), Provider: provider, Model: m, Feature: "coach-svc:" + feature,
		InputTokens: u.InputTokens, OutputTokens: u.OutputTokens, DurationMs: u.DurationMs, OK: err == nil}
	if err != nil {
		rec.Err = err.Error()
	}
	s.cfg.Usage.Record(ctx, rec)
}

func (s *Server) decode(w http.ResponseWriter, r *http.Request, v any) bool {
	r.Body = http.MaxBytesReader(w, r.Body, MaxBodyBytes)
	dec := json.NewDecoder(r.Body)
	if err := dec.Decode(v); err != nil {
		s.fail(w, http.StatusBadRequest, "bad_request", err)
		return false
	}
	return true
}

func (s *Server) unauthorized(w http.ResponseWriter, err error) {
	s.cfg.Log.Info("coach: proof rejected", "err", err)
	writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unverified"})
}

func (s *Server) quotaError(w http.ResponseWriter, r *http.Request, c caller, reason string, err error) {
	if !errors.Is(err, ErrQuotaUsed) {
		s.fail(w, http.StatusInternalServerError, "internal", err)
		return
	}
	st, _ := s.state(r.Context(), c)
	writeJSON(w, http.StatusPaymentRequired, map[string]any{"error": "quota", "reason": reason, "quota": st})
}

func (s *Server) modelError(w http.ResponseWriter, err error) {
	if ai.IsTransient(err) || errors.Is(err, context.DeadlineExceeded) {
		s.fail(w, http.StatusServiceUnavailable, "busy", err)
		return
	}
	s.fail(w, http.StatusBadGateway, "model", err)
}

func (s *Server) fail(w http.ResponseWriter, code int, kind string, err error) {
	if code >= 500 {
		s.cfg.Log.Warn("coach: request failed", "kind", kind, "err", err)
	}
	writeJSON(w, code, map[string]string{"error": kind})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}
