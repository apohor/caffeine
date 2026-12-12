// Command caffeine-coach is the hosted AI shot coach for the Caffeine iPhone app. It is configured from the environment so it runs the
// same way in a container or on a laptop:
//
//	COACH_BUNDLE_ID      the app's bundle id (required)
//	COACH_ENVIRONMENT    Production (default) or Sandbox. Sandbox accepts TestFlight and StoreKit sandbox purchases.
//	COACH_PRODUCTS       comma-separated Pro product ids (required)
//	COACH_FREE_PER_MONTH free analyses per install per month (default 5)
//	COACH_PRO_PER_DAY    fair-use cap per subscriber per day (default 40)
//	COACH_DB             SQLite file for the counts (default ./coach.db)
//	ADDR                 listen address (default :8080)
//	AI_PROVIDER          openai | anthropic | gemini (default: first one with a key)
//	OPENAI_API_KEY / OPENAI_MODEL, ANTHROPIC_API_KEY / ANTHROPIC_MODEL, GEMINI_API_KEY / GEMINI_MODEL
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/apohor/caffeine/internal/ai"
	"github.com/apohor/caffeine/internal/appstore"
	"github.com/apohor/caffeine/internal/coachsvc"
)

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	if err := run(log); err != nil {
		log.Error("caffeine-coach stopped", "err", err)
		os.Exit(1)
	}
}

func run(log *slog.Logger) error {
	policy := appstore.Policy{
		BundleID:    os.Getenv("COACH_BUNDLE_ID"),
		Environment: envOr("COACH_ENVIRONMENT", appstore.EnvProduction),
		Products:    map[string]bool{},
	}
	for _, p := range strings.Split(os.Getenv("COACH_PRODUCTS"), ",") {
		if p = strings.TrimSpace(p); p != "" {
			policy.Products[p] = true
		}
	}
	if policy.BundleID == "" || len(policy.Products) == 0 {
		return errors.New("COACH_BUNDLE_ID and COACH_PRODUCTS are required")
	}
	if policy.Environment != appstore.EnvProduction && policy.Environment != appstore.EnvSandbox {
		return fmt.Errorf("COACH_ENVIRONMENT must be %s or %s", appstore.EnvProduction, appstore.EnvSandbox)
	}

	provider, err := newProvider()
	if err != nil {
		return err
	}
	verifier, err := appstore.NewVerifier()
	if err != nil {
		return err
	}
	quota, err := coachsvc.OpenQuota(envOr("COACH_DB", "coach.db"))
	if err != nil {
		return err
	}
	defer quota.Close()

	srv, err := coachsvc.New(coachsvc.Config{
		Verifier:     verifier,
		Policy:       policy,
		Analyzer:     ai.NewAnalyzer(provider),
		Coach:        ai.NewCoach(provider),
		Comparator:   ai.NewComparator(provider),
		Namer:        ai.NewNamer(provider),
		BeanText:     ai.NewBeanTextReader(provider),
		Quota:        quota,
		FreePerMonth: envInt("COACH_FREE_PER_MONTH", 5),
		ProPerDay:    envInt("COACH_PRO_PER_DAY", 40),
		Log:          log,
	})
	if err != nil {
		return err
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	go func() { // keep a few months of counts, no more
		t := time.NewTicker(24 * time.Hour)
		defer t.Stop()
		for {
			_ = quota.Prune(ctx, time.Now().AddDate(0, -3, 0))
			select {
			case <-ctx.Done():
				return
			case <-t.C:
			}
		}
	}()

	hs := &http.Server{Addr: envOr("ADDR", ":8080"), Handler: srv, ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout: 30 * time.Second, WriteTimeout: 120 * time.Second}
	log.Info("caffeine-coach listening", "addr", hs.Addr, "bundle", policy.BundleID, "env", policy.Environment, "model", provider.Name())
	errc := make(chan error, 1)
	go func() { errc <- hs.ListenAndServe() }()
	select {
	case err := <-errc:
		return err
	case <-ctx.Done():
	}
	shut, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return hs.Shutdown(shut)
}

func newProvider() (ai.Provider, error) {
	timeout := 60 * time.Second
	name := strings.ToLower(os.Getenv("AI_PROVIDER"))
	if name == "" {
		switch {
		case os.Getenv("ANTHROPIC_API_KEY") != "":
			name = "anthropic"
		case os.Getenv("OPENAI_API_KEY") != "":
			name = "openai"
		case os.Getenv("GEMINI_API_KEY") != "":
			name = "gemini"
		}
	}
	switch name {
	case "anthropic":
		return ai.NewAnthropic(ai.AnthropicConfig{APIKey: os.Getenv("ANTHROPIC_API_KEY"), Model: envOr("ANTHROPIC_MODEL", "claude-haiku-4-5-20251001"), Timeout: timeout})
	case "openai":
		return ai.NewOpenAI(ai.OpenAIConfig{APIKey: os.Getenv("OPENAI_API_KEY"), Model: envOr("OPENAI_MODEL", "gpt-4o-mini"), Timeout: timeout})
	case "gemini":
		return ai.NewGemini(ai.GeminiConfig{APIKey: os.Getenv("GEMINI_API_KEY"), Model: envOr("GEMINI_MODEL", "gemini-2.5-flash"), Timeout: timeout})
	}
	return nil, errors.New("set AI_PROVIDER and its API key (ANTHROPIC_API_KEY, OPENAI_API_KEY or GEMINI_API_KEY)")
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func envInt(key string, fallback int) int {
	if n, err := strconv.Atoi(os.Getenv(key)); err == nil && n >= 0 {
		return n
	}
	return fallback
}
