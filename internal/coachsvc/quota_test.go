package coachsvc

import (
	"context"
	"database/sql"
	"errors"
	"path/filepath"
	"testing"
	"time"
)

func TestRepeatsAreCappedAndRefundable(t *testing.T) {
	q, err := OpenQuota(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer q.Close()
	ctx := context.Background()
	now := time.Date(2026, 12, 12, 10, 0, 0, 0, time.UTC)
	win := Window(now, true)
	if _, err := q.Reserve(ctx, "who", win, "analyze", "shot", 5, now); err != nil {
		t.Fatal(err)
	}
	var refunds []func()
	for i := 0; i < MaxRepeats; i++ {
		r, err := q.Reserve(ctx, "who", win, "analyze", "shot", 5, now)
		if err != nil {
			t.Fatalf("repeat %d refused: %v", i+1, err)
		}
		refunds = append(refunds, r)
	}
	if _, err := q.Reserve(ctx, "who", win, "analyze", "shot", 5, now); !errors.Is(err, ErrRepeatCap) || !errors.Is(err, ErrQuotaUsed) {
		t.Fatalf("repeat past the cap: err = %v, want ErrRepeatCap (wrapping ErrQuotaUsed)", err)
	}
	if n, _ := q.Used(ctx, "who", win); n != 1 {
		t.Fatalf("repeats were charged: used = %d, want 1", n)
	}
	// A failed model call gives its resend back.
	refunds[0]()
	if _, err := q.Reserve(ctx, "who", win, "analyze", "shot", 5, now); err != nil {
		t.Fatalf("refunded repeat not usable: %v", err)
	}
	// Another shot and another window are unaffected.
	if _, err := q.Reserve(ctx, "who", win, "analyze", "other", 5, now); err != nil {
		t.Fatal(err)
	}
	if _, err := q.Reserve(ctx, "who", Window(now.AddDate(0, 0, 1), true), "analyze", "shot", 5, now.AddDate(0, 0, 1)); err != nil {
		t.Fatal(err)
	}
}

func TestOpenQuotaAddsRepeatsColumnToAnOldFile(t *testing.T) {
	path := filepath.Join(t.TempDir(), "q.db")
	old, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := old.Exec(`CREATE TABLE coach_charges (who TEXT NOT NULL, win TEXT NOT NULL, feature TEXT NOT NULL, shot TEXT NOT NULL, at_unix INTEGER NOT NULL, PRIMARY KEY (who, win, feature, shot))`); err != nil {
		t.Fatal(err)
	}
	old.Close()
	q, err := OpenQuota(path)
	if err != nil {
		t.Fatalf("open old file: %v", err)
	}
	defer q.Close()
	now := time.Now()
	if _, err := q.Reserve(context.Background(), "who", Window(now, false), "analyze", "s", 5, now); err != nil {
		t.Fatal(err)
	}
	if _, err := q.Reserve(context.Background(), "who", Window(now, false), "analyze", "s", 5, now); err != nil {
		t.Fatal(err)
	}
}
