# GitOps (ArgoCD)

| Dosya | Görevi |
| --- | --- |
| `argocd/values.yaml` | ArgoCD'nin kendi kurulum ayarları |
| `apps/project.yaml` | AppProject: izin verilen repo ve namespace |
| `apps/online-boutique.yaml` | Application: hangi chart, hangi values, nereye |
| `apps/platform-project.yaml` | Cluster araçları için ayrı AppProject |
| `apps/metrics-server.yaml` | CPU/bellek ölçümü, HPA bunu okur |
| `envs/lab/values.yaml` | Uygulamanın lab ayarları: ECR adresi, image tag'i, HPA |

Komutlar repo kökünde çalıştırılır. Node'lar `Ready` olmalı.

## 1. ArgoCD'yi kur

```
helm upgrade --install argocd argo-cd \
  --repo https://argoproj.github.io/argo-helm --version 10.20.12 \
  --namespace argocd --create-namespace \
  -f gitops/argocd/values.yaml --wait
kubectl get pods -n argocd
```

## 2. Uygulamayı tanıt

```
kubectl apply -f gitops/apps/platform-project.yaml
kubectl apply -f gitops/apps/metrics-server.yaml
kubectl apply -f gitops/apps/project.yaml
kubectl apply -f gitops/apps/online-boutique.yaml
kubectl get application -n argocd -w
```

## 3. Arayüzlere gir

```
kubectl get secret argocd-initial-admin-secret -n argocd -o jsonpath='{.data.password}' | base64 -d
kubectl port-forward svc/argocd-server -n argocd 8080:443        # https://localhost:8080, kullanıcı: admin
kubectl port-forward svc/frontend -n online-boutique 8081:80     # http://localhost:8081
```

## HPA demosu

Birinci terminalde izle:

```
kubectl get hpa frontend -n online-boutique -w
```

İkinci terminalde yük ver, durdurmak için Ctrl+C:

```
kubectl run load -n online-boutique --rm -it --restart=Never --image=busybox:1.38.0 -- \
  sh -c 'for i in 1 2 3 4 5 6 7 8; do (while true; do wget -q -O /dev/null http://frontend; done) & done; wait'
```

## Kaldırma

Önce uygulama, sonra ArgoCD. Tersi yapılırsa finalizer'ı işleyecek kimse kalmaz ve Application silinirken takılır.

```
kubectl delete -f gitops/apps/online-boutique.yaml
kubectl delete -f gitops/apps/metrics-server.yaml
helm uninstall argocd -n argocd
```
