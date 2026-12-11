package ai

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
)

// captureProvider records the prompts it was given.
type captureProvider struct {
	system, user string
	reply        string
}

func (c *captureProvider) Name() string { return "test:capture" }
func (c *captureProvider) Complete(_ context.Context, system, user string) (string, TokenUsage, error) {
	c.system, c.user = system, user
	return c.reply, TokenUsage{InputTokens: 10, OutputTokens: 5}, nil
}

func scaleSamples(t *testing.T) json.RawMessage {
	t.Helper()
	var ss []sample
	w := 0.0
	for i := 0; i < 40; i++ {
		var s sample
		s.ProfileTime = float64(i) * 750
		if i > 6 {
			s.Shot.Flow = 1.8
			w += 1.35
		}
		s.Shot.Weight = w
		ss = append(ss, s)
	}
	b, err := json.Marshal(ss)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestAnalyzeScaleShotUsesScalePrompt(t *testing.T) {
	p := &captureProvider{reply: "RATING: 6/10 fine\n\nA bit fast."}
	out, err := NewAnalyzer(p).Analyze(context.Background(), ShotInput{
		Name:      "Morning",
		Source:    SourceScale,
		Taste:     "Sour",
		DoseGrams: 18,
		Samples:   scaleSamples(t),
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Rating == nil || out.Rating.Score != 6 {
		t.Fatalf("rating = %+v", out.Rating)
	}
	if p.system != scaleSystemPrompt {
		t.Fatal("scale shot did not use the scale system prompt")
	}
	for _, want := range []string{"Bluetooth scale", "Dose: 18 g", "Taste verdict: sour", "t_s  | flow_gs | weight_g"} {
		if !strings.Contains(p.user, want) {
			t.Errorf("user prompt lacks %q:\n%s", want, p.user)
		}
	}
	if strings.Contains(p.user, "pressure_bar") || strings.Contains(p.user, "Profile:") {
		t.Errorf("scale prompt mentions pressure or a profile:\n%s", p.user)
	}
}

func TestAnalyzeMachineShotUnchanged(t *testing.T) {
	p := &captureProvider{reply: "RATING: 8/10 good\n\nNice."}
	if _, err := NewAnalyzer(p).Analyze(context.Background(), ShotInput{
		Name:        "Morning",
		ProfileName: "Classic",
		Samples:     scaleSamples(t),
	}); err != nil {
		t.Fatal(err)
	}
	if p.system != systemPrompt {
		t.Fatal("machine shot did not use the machine system prompt")
	}
	if !strings.Contains(p.user, "pressure_bar") || !strings.Contains(p.user, `Profile: "Classic"`) {
		t.Errorf("machine prompt changed:\n%s", p.user)
	}
	if strings.Contains(p.user, "Taste verdict") || strings.Contains(p.user, "Dose:") {
		t.Errorf("machine prompt shows facts that were not given:\n%s", p.user)
	}
}

func TestCoachPromptForScaleShot(t *testing.T) {
	got := buildCoachPrompt(CoachInput{Shot: ShotInput{Name: "A", Source: SourceScale, Taste: "bitter", Samples: scaleSamples(t)}})
	for _, want := range []string{"Bluetooth scale", "var_key must be empty", "Taste verdict: bitter"} {
		if !strings.Contains(got, want) {
			t.Errorf("coach prompt lacks %q:\n%s", want, got)
		}
	}
}
