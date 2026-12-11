package appstore

import (
	"errors"
	"fmt"
	"strings"
	"time"
)

// TransactionInfo is a decoded signed transaction (JWSTransactionDecodedPayload): the fields the coach reads.
type TransactionInfo struct {
	OriginalTransactionID string `json:"originalTransactionId"`
	TransactionID         string `json:"transactionId"`
	BundleID              string `json:"bundleId"`
	ProductID             string `json:"productId"`
	Type                  string `json:"type"`
	Environment           string `json:"environment"`
	PurchaseDate          int64  `json:"purchaseDate"`
	ExpiresDate           int64  `json:"expiresDate"`
	RevocationDate        int64  `json:"revocationDate"`
	SignedDate            int64  `json:"signedDate"`
}

// AppTransactionInfo is a decoded app transaction (AppTransaction.shared's jwsRepresentation): Apple's proof that this Apple account got
// the app from the App Store (or TestFlight). The free tier is counted per app transaction, so it needs no account of our own.
type AppTransactionInfo struct {
	AppTransactionID     string `json:"appTransactionId"`
	BundleID             string `json:"bundleId"`
	ReceiptType          string `json:"receiptType"` // Production, Sandbox or Xcode
	OriginalPurchaseDate int64  `json:"originalPurchaseDate"`
	OriginalAppVersion   string `json:"originalApplicationVersion"`
	SignedDate           int64  `json:"signedDate"`
}

func ms(v int64) time.Time {
	if v <= 0 {
		return time.Time{}
	}
	return time.UnixMilli(v).UTC()
}

// Expires is the end of the paid period (zero: none).
func (t TransactionInfo) Expires() time.Time { return ms(t.ExpiresDate) }

// Subscription is whether this is an auto-renewable subscription, the only kind Pro is sold as.
func (t TransactionInfo) Subscription() bool {
	return t.Type == "" || t.Type == "Auto-Renewable Subscription"
}

// Key is the free-tier counting key for an app transaction. appTransactionId is unique per Apple account and app; Apple added it in 2025,
// so an older payload without it falls back to the original purchase time, which is still per account and purchase.
func (a AppTransactionInfo) Key() string {
	if a.AppTransactionID != "" {
		return "app:" + a.AppTransactionID
	}
	if a.OriginalPurchaseDate > 0 {
		return fmt.Sprintf("app-opd:%d:%s", a.OriginalPurchaseDate, a.OriginalAppVersion)
	}
	return ""
}

// Environments a deployment accepts: exactly one.
const (
	EnvProduction = "Production"
	EnvSandbox    = "Sandbox"
)

// Policy is what this deployment accepts: its bundle, its environment and the product ids Pro is sold as.
type Policy struct {
	BundleID    string
	Environment string
	Products    map[string]bool
}

// ErrRejected is a genuine Apple-signed value that is not for this deployment, or not a live subscription.
var ErrRejected = errors.New("appstore: not accepted by this deployment")

// CheckApp accepts an app transaction for this bundle and environment and returns its counting key.
func (p Policy) CheckApp(a AppTransactionInfo) (string, error) {
	if a.BundleID != p.BundleID {
		return "", fmt.Errorf("%w: bundle", ErrRejected)
	}
	if !strings.EqualFold(a.ReceiptType, p.Environment) {
		return "", fmt.Errorf("%w: environment", ErrRejected)
	}
	k := a.Key()
	if k == "" {
		return "", fmt.Errorf("%w: no app transaction id", ErrRejected)
	}
	return k, nil
}

// CheckPro accepts a signed transaction that is a live, unrevoked Pro subscription for this deployment at now, and returns the
// subscription's original transaction id (stable across renewals) and its period end.
func (p Policy) CheckPro(t TransactionInfo, now time.Time) (string, time.Time, error) {
	switch {
	case t.BundleID != p.BundleID:
		return "", time.Time{}, fmt.Errorf("%w: bundle", ErrRejected)
	case t.Environment != p.Environment:
		return "", time.Time{}, fmt.Errorf("%w: environment", ErrRejected)
	case !p.Products[t.ProductID] || !t.Subscription():
		return "", time.Time{}, fmt.Errorf("%w: product", ErrRejected)
	case t.OriginalTransactionID == "":
		return "", time.Time{}, fmt.Errorf("%w: no original transaction id", ErrRejected)
	case t.RevocationDate > 0:
		return "", time.Time{}, fmt.Errorf("%w: revoked", ErrRejected)
	case !t.Expires().After(now):
		return "", time.Time{}, fmt.Errorf("%w: expired", ErrRejected)
	}
	return t.OriginalTransactionID, t.Expires(), nil
}
