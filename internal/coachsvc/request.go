package coachsvc

import (
	"encoding/json"
	"errors"
	"strings"

	"github.com/apohor/caffeine/internal/ai"
)

// Limits on what a request may carry, so one call can't run up a large prompt.
const (
	MaxBodyBytes   = 512 << 10
	MaxSamples     = 3000
	MaxProfileSize = 64 << 10
	MaxSiblings    = 5
	MaxBeanText    = 4000
	maxText        = 500
)

// Sample is one reading of the app's common shot format: seconds since the shot started, grams in the cup, and flow, pressure and
// temperature when the source measures them. A scale gives t, w and f (g/s); the Meticulous machine gives all five.
type Sample struct {
	T    float64  `json:"t"`
	W    float64  `json:"w"`
	F    *float64 `json:"f,omitempty"`
	P    *float64 `json:"p,omitempty"`
	Temp *float64 `json:"temp,omitempty"`
}

// Bean is the bag the shot was pulled with.
type Bean struct {
	Name       string `json:"name"`
	Roaster    string `json:"roaster"`
	Origin     string `json:"origin"`
	Process    string `json:"process"`
	RoastLevel string `json:"roast_level"`
	RoastDate  string `json:"roast_date"` // yyyy-mm-dd
	Notes      string `json:"notes"`
}

// Shot is a shot as the app sends it.
type Shot struct {
	ID          string          `json:"id"`
	Name        string          `json:"name"`
	ProfileName string          `json:"profile_name"`
	Source      string          `json:"source"` // meticulous, decent_scale, bookoo
	Taste       string          `json:"taste"`  // sour, bitter, balanced or empty
	DoseGrams   float64         `json:"dose_g"`
	Grind       string          `json:"grind"`
	GrindRPM    *float64        `json:"grind_rpm,omitempty"`
	Rating      *int            `json:"rating,omitempty"` // the barista's 1..5
	Note        string          `json:"note"`
	Bean        *Bean           `json:"bean,omitempty"`
	Profile     json.RawMessage `json:"profile,omitempty"`
	Samples     []Sample        `json:"samples"`
}

// Proof is what the app sends instead of an account: Apple-signed values that the service checks.
type Proof struct {
	// AppTransaction is AppTransaction.shared's JWS: required, it is who the free tier counts.
	AppTransaction string `json:"app_transaction"`
	// Transaction is the current Pro entitlement's signed transaction, when there is one.
	Transaction string `json:"transaction,omitempty"`
}

// AnalyzeRequest is POST /v1/analyze.
type AnalyzeRequest struct {
	Proof
	Shot Shot `json:"shot"`
}

// CoachRequest is POST /v1/coach.
type CoachRequest struct {
	Proof
	Shot     Shot             `json:"shot"`
	Siblings []ai.ShotSummary `json:"siblings"`
}

// CompareRequest is POST /v1/compare: two shots, side by side. Each carries its own rating and note.
type CompareRequest struct {
	Proof
	A Shot `json:"a"`
	B Shot `json:"b"`
}

// ProfileNameRequest is POST /v1/profile-name.
type ProfileNameRequest struct {
	Proof
	Profile     json.RawMessage `json:"profile"`
	CurrentName string          `json:"current_name"`
}

// BeanTextRequest is POST /v1/bean-text: text the phone recognised on a bag.
type BeanTextRequest struct {
	Proof
	Text string `json:"text"`
}

var errBadShot = errors.New("bad shot")

func clip(s string) string {
	s = strings.TrimSpace(s)
	if len(s) > maxText {
		return s[:maxText]
	}
	return s
}

// historySample is the machine's /api/v1/history point shape, which internal/ai reads.
type historySample struct {
	Time        float64 `json:"time"`
	ProfileTime float64 `json:"profile_time"`
	Shot        struct {
		Pressure        float64 `json:"pressure"`
		Flow            float64 `json:"flow"`
		Weight          float64 `json:"weight"`
		GravimetricFlow float64 `json:"gravimetric_flow"`
		Temperature     float64 `json:"temperature"`
	} `json:"shot"`
}

func isScaleSource(src string) bool {
	switch strings.ToLower(src) {
	case "", "meticulous":
		return false
	default:
		return true
	}
}

// toInput validates a shot and turns it into the analyzer's input.
func (s Shot) toInput() (ai.ShotInput, error) {
	if strings.TrimSpace(s.ID) == "" || len(s.ID) > 200 || len(s.Samples) < 2 || len(s.Samples) > MaxSamples || len(s.Profile) > MaxProfileSize {
		return ai.ShotInput{}, errBadShot
	}
	scale := isScaleSource(s.Source)
	hs := make([]historySample, len(s.Samples))
	for i, p := range s.Samples {
		var h historySample
		h.Time = p.T * 1000
		h.ProfileTime = p.T * 1000
		h.Shot.Weight = p.W
		if p.F != nil {
			h.Shot.Flow = *p.F
			h.Shot.GravimetricFlow = *p.F
		}
		if p.P != nil && !scale {
			h.Shot.Pressure = *p.P
		}
		if p.Temp != nil {
			h.Shot.Temperature = *p.Temp
		}
		hs[i] = h
	}
	raw, err := json.Marshal(hs)
	if err != nil {
		return ai.ShotInput{}, err
	}
	in := ai.ShotInput{
		Name:        clip(s.Name),
		ProfileName: clip(s.ProfileName),
		Samples:     raw,
		Grind:       clip(s.Grind),
		GrindRPM:    s.GrindRPM,
		Taste:       clip(s.Taste),
		DoseGrams:   s.DoseGrams,
		Source:      ai.SourceMeticulous,
	}
	if scale {
		in.Source = ai.SourceScale
	} else if len(s.Profile) > 0 && json.Valid(s.Profile) {
		in.Profile = s.Profile
	}
	if in.Name == "" {
		in.Name = "Shot"
	}
	if b := s.Bean; b != nil {
		in.Bean = &ai.BeanInfo{Name: clip(b.Name), Roaster: clip(b.Roaster), Origin: clip(b.Origin), Process: clip(b.Process),
			RoastLevel: clip(b.RoastLevel), RoastDate: clip(b.RoastDate), Notes: clip(b.Notes)}
	}
	return in, nil
}
