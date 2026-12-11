# caffeine-coach Helm chart

The hosted AI shot coach for the Caffeine iPhone app ([docs/COACH.md](../../../docs/COACH.md)). One Deployment, one
replica, a small PVC for the SQLite usage counts, and an optional Ingress. Laid out like the Rivolt chart, for the same
k3s cluster.

## Install

```bash
# 1. The AI provider key, in a Secret you manage (or ExternalSecrets / SOPS). Every key becomes an env var.
kubectl create namespace caffeine
kubectl -n caffeine create secret generic caffeine-coach-ai --from-literal=ANTHROPIC_API_KEY=...

# 2. The chart. Pin the image to a published caffeine release.
helm install coach ./deploy/helm/caffeine-coach --namespace caffeine \
  --set image.tag=1.1.0 \
  --set ingress.enabled=true \
  --set 'ingress.hosts[0].host=coach.example.com' \
  --set 'ingress.hosts[0].paths[0].path=/' \
  --set 'ingress.hosts[0].paths[0].pathType=Prefix' \
  --set 'ingress.tls[0].secretName=caffeine-coach-tls' \
  --set 'ingress.tls[0].hosts[0]=coach.example.com'

# 3. Check it.
kubectl -n caffeine port-forward svc/coach-caffeine-coach 8080:80
curl http://localhost:8080/healthz
```

Then build the iPhone app with `COACH_URL=https://coach.example.com` (the TestFlight workflow reads the `COACH_URL`
variable of its `testflight` environment).

The image `ghcr.io/apohor/caffeine-coach` is published by `build.yml` on every `vX.Y.Z` tag, beside
`ghcr.io/apohor/caffeine`. It exists from the first release tag that includes the coach.

## Argo CD

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: caffeine-coach
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/apohor/caffeine
    targetRevision: main
    path: deploy/helm/caffeine-coach
    helm:
      valuesObject:
        image:
          tag: "1.1.0"
        ingress:
          enabled: true
          hosts:
            - host: coach.example.com
              paths: [{ path: /, pathType: Prefix }]
          tls:
            - secretName: caffeine-coach-tls
              hosts: [coach.example.com]
  destination:
    server: https://kubernetes.default.svc
    namespace: caffeine
  syncPolicy:
    syncOptions: [CreateNamespace=true]
```

## Values that must match the app

| Value | Must match |
| --- | --- |
| `coach.bundleId` | `PRODUCT_BUNDLE_IDENTIFIER` in `ios/project.yml` |
| `coach.products` | The Pro product ids in App Store Connect and `ios/Caffeine/Store/ProStore.swift` |
| `coach.environment` | `Production` for App Store builds only; `Sandbox` for TestFlight and StoreKit sandbox testers |

One replica only: the counts are one SQLite file, so the Deployment uses `Recreate` and the PVC is kept on uninstall.
