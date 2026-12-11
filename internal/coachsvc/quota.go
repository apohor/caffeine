package coachsvc

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"time"

	_ "modernc.org/sqlite" // database/sql driver "sqlite"
)

// Quota counts AI calls per subscriber or per app install, per window. It is the only state the service keeps: a hashed key, the window,
// the feature and a hash of the shot id (so a retry of the same shot is not charged twice). No shot data, no names, no device ids.
type Quota struct {
	db *sql.DB
}

// OpenQuota opens (or creates) the SQLite file at path. ":memory:" works for tests.
func OpenQuota(path string) (*Quota, error) {
	dsn := path
	if path != ":memory:" {
		dsn = path + "?_pragma=journal_mode(WAL)&_pragma=busy_timeout(5000)"
	}
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	// One writer: Reserve's check-then-insert must not interleave.
	db.SetMaxOpenConns(1)
	if _, err := db.Exec(`
CREATE TABLE IF NOT EXISTS coach_charges (
    who       TEXT NOT NULL,
    win       TEXT NOT NULL,
    feature   TEXT NOT NULL,
    shot      TEXT NOT NULL,
    at_unix   INTEGER NOT NULL,
    PRIMARY KEY (who, win, feature, shot)
)`); err != nil {
		db.Close()
		return nil, fmt.Errorf("quota schema: %w", err)
	}
	return &Quota{db: db}, nil
}

// Close closes the database.
func (q *Quota) Close() error { return q.db.Close() }

// ErrQuotaUsed means the window's allowance is spent.
var ErrQuotaUsed = errors.New("coachsvc: quota used")

func hash(s string) string {
	sum := sha256.Sum256([]byte(s))
	return hex.EncodeToString(sum[:16])
}

// Window names the counting period that contains now: a UTC day or a UTC month.
func Window(now time.Time, daily bool) string {
	if daily {
		return now.UTC().Format("2006-01-02")
	}
	return now.UTC().Format("2006-01")
}

// Reserve charges one call to who in win, unless this shot was already charged for this feature in the window (then it is free).
// Features share the limit. It returns a refund func for when the model call fails.
func (q *Quota) Reserve(ctx context.Context, who, win, feature, shotID string, limit int, now time.Time) (refund func(), err error) {
	w, s := hash(who), hash(shotID)
	tx, err := q.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback() //nolint:errcheck // no-op after Commit
	var dup int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM coach_charges WHERE who = ? AND win = ? AND feature = ? AND shot = ?`, w, win, feature, s).Scan(&dup); err != nil {
		return nil, err
	}
	if dup > 0 {
		return func() {}, tx.Commit()
	}
	var used int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM coach_charges WHERE who = ? AND win = ?`, w, win).Scan(&used); err != nil {
		return nil, err
	}
	if used >= limit {
		return nil, ErrQuotaUsed
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO coach_charges (who, win, feature, shot, at_unix) VALUES (?, ?, ?, ?, ?)`, w, win, feature, s, now.Unix()); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return func() {
		_, _ = q.db.ExecContext(context.Background(), `DELETE FROM coach_charges WHERE who = ? AND win = ? AND feature = ? AND shot = ?`, w, win, feature, s)
	}, nil
}

// Used is how many calls who has been charged in win.
func (q *Quota) Used(ctx context.Context, who, win string) (int, error) {
	var n int
	err := q.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM coach_charges WHERE who = ? AND win = ?`, hash(who), win).Scan(&n)
	return n, err
}

// Prune deletes charges older than keep, so the table holds a few months at most.
func (q *Quota) Prune(ctx context.Context, before time.Time) error {
	_, err := q.db.ExecContext(ctx, `DELETE FROM coach_charges WHERE at_unix < ?`, before.Unix())
	return err
}
