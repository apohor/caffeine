package coachsvc

import (
	"context"
	"database/sql"
	"errors"
	"path/filepath"
	"testing"
	"time"
)

func TestResendsAreFreeThenChargedAndRefundable(t *testing.T) {
	q, err := OpenQuota(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer q.Close()
	ctx := context.Background()
	now := time.Date(2026, 12, 12, 10, 0, 0, 0, time.UTC)
	win := Window(now, true)
	const limit = 3
	if _, err := q.Reserve(ctx, "who", win, "analyze", "shot", limit, now); err != nil {
		t.Fatal(err)
	}
	var refunds []func()
	for i := 0; i < MaxRepeats; i++ {
		r, err := q.Reserve(ctx, "who", win, "analyze", "shot", limit, now)
		if err != nil {
			t.Fatalf("free resend %d refused: %v", i+1, err)
		}
		refunds = append(refunds, r)
	}
	if n, _ := q.Used(ctx, "who", win); n != 1 {
		t.Fatalf("free resends were charged: used = %d, want 1", n)
	}
	// The next resends cost allowance like new calls: 1 + 2 = limit, then refused with the real reason.
	var paid []func()
	for i := 0; i < 2; i++ {
		r, err := q.Reserve(ctx, "who", win, "analyze", "shot", limit, now)
		if err != nil {
			t.Fatalf("charged resend %d: %v", i+1, err)
		}
		paid = append(paid, r)
	}
	if n, _ := q.Used(ctx, "who", win); n != 3 {
		t.Fatalf("used = %d, want 3", n)
	}
	if _, err := q.Reserve(ctx, "who", win, "analyze", "shot", limit, now); !errors.Is(err, ErrQuotaUsed) {
		t.Fatalf("past the allowance: err = %v, want ErrQuotaUsed", err)
	}
	// A failed model call gives the charge back, and a free resend back too.
	paid[1]()
	refunds[0]()
	if n, _ := q.Used(ctx, "who", win); n != 2 {
		t.Fatalf("after refund used = %d, want 2", n)
	}
	if _, err := q.Reserve(ctx, "who", win, "analyze", "shot", limit, now); err != nil {
		t.Fatalf("refunded free resend not usable: %v", err)
	}
	// Another day is a new window.
	if _, err := q.Reserve(ctx, "who", Window(now.AddDate(0, 0, 1), true), "analyze", "shot", limit, now.AddDate(0, 0, 1)); err != nil {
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
