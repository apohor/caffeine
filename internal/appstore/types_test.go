package appstore

import (
	"errors"
	"testing"
	"time"
)

func TestPolicyCheckPro(t *testing.T) {
	now := time.Date(2026, 12, 11, 12, 0, 0, 0, time.UTC)
	p := Policy{BundleID: "b", Environment: EnvProduction, Products: map[string]bool{"b.pro.monthly": true}}
	good := TransactionInfo{OriginalTransactionID: "100", BundleID: "b", ProductID: "b.pro.monthly", Type: "Auto-Renewable Subscription",
		Environment: EnvProduction, ExpiresDate: now.Add(time.Hour).UnixMilli()}
	if id, end, err := p.CheckPro(good, now); err != nil || id != "100" || !end.Equal(now.Add(time.Hour).Truncate(time.Millisecond)) {
		t.Fatalf("good: %q %v %v", id, end, err)
	}
	bad := map[string]func(*TransactionInfo){
		"other bundle":     func(x *TransactionInfo) { x.BundleID = "c" },
		"sandbox":          func(x *TransactionInfo) { x.Environment = EnvSandbox },
		"other product":    func(x *TransactionInfo) { x.ProductID = "b.tip" },
		"not subscription": func(x *TransactionInfo) { x.Type = "Consumable" },
		"no original id":   func(x *TransactionInfo) { x.OriginalTransactionID = "" },
		"revoked":          func(x *TransactionInfo) { x.RevocationDate = now.UnixMilli() },
		"expired":          func(x *TransactionInfo) { x.ExpiresDate = now.Add(-time.Second).UnixMilli() },
		"no expiry at all": func(x *TransactionInfo) { x.ExpiresDate = 0 },
	}
	for name, mut := range bad {
		x := good
		mut(&x)
		if _, _, err := p.CheckPro(x, now); !errors.Is(err, ErrRejected) {
			t.Errorf("%s: %v", name, err)
		}
	}
}

func TestPolicyCheckApp(t *testing.T) {
	p := Policy{BundleID: "b", Environment: EnvSandbox}
	if k, err := p.CheckApp(AppTransactionInfo{AppTransactionID: "7", BundleID: "b", ReceiptType: "Sandbox"}); err != nil || k != "app:7" {
		t.Fatalf("%q %v", k, err)
	}
	if k, err := p.CheckApp(AppTransactionInfo{BundleID: "b", ReceiptType: "Sandbox", OriginalPurchaseDate: 5, OriginalAppVersion: "1"}); err != nil || k != "app-opd:5:1" {
		t.Fatalf("fallback key %q %v", k, err)
	}
	for name, a := range map[string]AppTransactionInfo{
		"other bundle":  {AppTransactionID: "7", BundleID: "c", ReceiptType: "Sandbox"},
		"xcode receipt": {AppTransactionID: "7", BundleID: "b", ReceiptType: "Xcode"},
		"no key":        {BundleID: "b", ReceiptType: "Sandbox"},
	} {
		if _, err := p.CheckApp(a); !errors.Is(err, ErrRejected) {
			t.Errorf("%s: %v", name, err)
		}
	}
}
