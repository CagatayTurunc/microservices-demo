# GitOps (ArgoCD)

| Dosya | Görevi |
| --- | --- |
| `argocd/values.yaml` | ArgoCD'nin kendi kurulum ayarları |
| `apps/project.yaml` | AppProject: izin verilen repo ve namespace |
| `apps/online-boutique.yaml` | Application: hangi chart, hangi values, nereye |
| `envs/lab/values.yaml` | Uygulamanın lab ayarları: ECR adresi, image tag'i |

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

## Kaldırma

Önce uygulama, sonra ArgoCD. Tersi yapılırsa finalizer'ı işleyecek kimse kalmaz ve Application silinirken takılır.

```
kubectl delete -f gitops/apps/online-boutique.yaml
helm uninstall argocd -n argocd
```
