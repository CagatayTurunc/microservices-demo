# GitOps (ArgoCD)

| Dosya | Görevi |
| --- | --- |
| `argocd/values.yaml` | ArgoCD'nin kendi kurulum ayarları |
| `root.yaml` | App of apps: `apps/` altındaki her şeyi ArgoCD'ye tanıtır |
| `apps/project.yaml` | AppProject: izin verilen repo ve namespace |
| `apps/online-boutique.yaml` | Application: hangi chart, hangi values, nereye |
| `apps/platform-project.yaml` | Cluster araçları için ayrı AppProject |
| `apps/metrics-server.yaml` | CPU/bellek ölçümü, HPA bunu okur |
| `apps/vault.yaml` | Vault sunucusu (veri DynamoDB'de, kilit anahtarı KMS'te) |
| `apps/vault-secrets-operator.yaml` | Vault'taki değeri Kubernetes Secret'ına kopyalar |
| `apps/cluster-autoscaler.yaml` | Pod sığmayınca node ekler, boş node'u kapatır |
| `apps/kube-prometheus-stack.yaml`, `monitoring/` | Metrikler: Prometheus, Grafana, Alertmanager |
| `apps/eck-operator.yaml`, `apps/logging.yaml`, `logging/` | Loglar: Elasticsearch, Kibana, Fluent Bit |
| `apps/tracing.yaml`, `tracing/` | İzler: OpenTelemetry Collector, Jaeger |
| `apps/aws-load-balancer-controller.yaml` | Service'e göre AWS'de load balancer açar ve siler |
| `apps/traefik.yaml`, `traefik/` | Dış trafiğin giriş kapısı, tek load balancer |
| `apps/cloudflared.yaml`, `cloudflared/` | Cloudflare Tunnel'ın cluster içindeki ucu |
| `apps/policies.yaml`, `policies/` | Cluster kuralları: tag'siz ya da herkese açık load balancer reddedilir |
| `vault/setup.sh` | Vault'un ilk ayarları: giriş, izin, ilk değer |
| `rancher/values.yaml` | Rancher'ın kurulum ayarları (Helm ile kurulur) |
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

## 2. Uygulamaları tanıt (app of apps)

```
kubectl apply -f gitops/root.yaml
kubectl get application -n argocd -w
```

`apps/` altındaki bütün proje ve uygulamalar buradan gelir. Aşağıdaki bölümlerdeki `kubectl apply` komutları
sadece araçları tek tek kurmak içindir. Sıfırdan kurulumda Vault'un ilk ayarı (`vault/setup.sh`) yapılana kadar
Vault'tan secret okuyan uygulamalar bekler.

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

## Vault

Önce AWS tarafı: `case-lab-infra/live/lab/eu-west-1/vault` içinde `terragrunt apply`. Sonra:

```
kubectl apply -f gitops/apps/platform-project.yaml -f gitops/apps/vault.yaml -f gitops/apps/vault-secrets-operator.yaml
kubectl exec -it -n vault vault-0 -- vault operator init -recovery-shares=1 -recovery-threshold=1
bash gitops/vault/setup.sh
```

`init` bir kez çalıştırılır. Çıktısındaki recovery key ve root token parola yöneticisine kaydedilir, repoya yazılmaz.
Ardından `envs/lab/values.yaml` içinde `frontend.vault.enabled: true` yapılıp push'lanır.

## Cluster Autoscaler

Önce AWS tarafı: `case-lab-infra/live/lab/eu-west-1/cluster-autoscaler` içinde `terragrunt apply`. Sonra:

```
kubectl apply -f gitops/apps/platform-project.yaml -f gitops/apps/cluster-autoscaler.yaml
kubectl rollout status deploy/cluster-autoscaler -n kube-system
caffeinate -i bash gitops/demo/autoscaler-demo.sh
```

Gece node'ları kapatmadan önce autoscaler durdurulur, node'lar açılınca `--replicas=1` ile geri açılır:

```
kubectl scale deploy/cluster-autoscaler -n kube-system --replicas=0
```

## Metrikler

```
bash gitops/vault/setup.sh
kubectl apply -f gitops/apps/platform-project.yaml -f gitops/apps/kube-prometheus-stack.yaml
kubectl port-forward svc/kube-prometheus-stack-grafana -n cluster-monitoring 3000:80      # http://localhost:3000
```

## Loglar

```
bash gitops/vault/setup.sh
kubectl apply -f gitops/apps/platform-project.yaml -f gitops/apps/eck-operator.yaml
kubectl rollout status statefulset/elastic-operator -n elastic-system
kubectl apply -f gitops/apps/logging.yaml
kubectl port-forward svc/kibana-kb-http -n cluster-logging 5601:5601                      # https://localhost:5601, kullanıcı: elastic
```

Kalıcı disk yok. Node'lar kapanıp açıldıktan sonra Elasticsearch eski cluster'ını arar ve açılamaz.
Kaynak silinir, ArgoCD boş olarak yeniden oluşturur:

```
kubectl delete elasticsearch elasticsearch -n cluster-logging
```

## İzler (trace)

Önce Collector ve Jaeger, sonra `envs/lab/values.yaml` içindeki `tracing: true` commit'lenir.

```
kubectl apply -f gitops/apps/platform-project.yaml -f gitops/apps/tracing.yaml
kubectl port-forward svc/jaeger -n cluster-tracing 16686:16686                            # http://localhost:16686
```

## Rancher

Önce `case-lab-infra` tarafında node security group'unda 6666 portu açık olmalı (`modules/eks`). Sonra:

```
helm upgrade --install rancher rancher \
  --repo https://releases.rancher.com/server-charts/stable --version 2.16.0 \
  --namespace cattle-system --create-namespace \
  -f gitops/rancher/values.yaml
kubectl rollout status deploy/rancher -n cattle-system --timeout=10m
kubectl port-forward svc/rancher -n cattle-system 8443:443       # https://localhost:8443
```

## Dışarı açma (Traefik ve load balancer)

Önce AWS tarafı: `case-lab-infra/live/lab/eu-west-1/lb-controller` içinde `terragrunt apply`. Çıkan `prefix_list_id`,
`traefik/values.yaml` içindeki `prefix-lists` satırına yazılır.

Açmak ve kapatmak için `traefik/values.yaml` içindeki `type` değiştirilip commit'lenir: `LoadBalancer` ya da `ClusterIP`.
Load balancer node'larda değil AWS'de durur, node'lar kapansa da ücreti işler. Onu silen controller ise node'da çalışır.
Bu yüzden önce load balancer kapatılır, sonra Autoscaler, en son node'lar.

```
kubectl get svc traefik -n traefik
aws elbv2 describe-load-balancers --names case-lab-cagatay --region eu-west-1
```

Kapandıysa ikinci komut `LoadBalancerNotFound` der.

## Cloudflare Tunnel (HTTPS, CDN, DDoS koruması)

Yol: ziyaretçi, Cloudflare, `cloudflared`, Traefik, `frontend`. Load balancer gerekmez, `traefik/values.yaml` içinde `ClusterIP` kalır.

1. `case-lab-infra/live/lab/eu-west-1/cloudflare` içinde `CLOUDFLARE_API_TOKEN` ile `terragrunt apply`.
2. `bash gitops/vault/setup.sh`, sonra tunnel token'ı Vault'ta `secret/cloudflared/tunnel` yoluna, `token` alanına konur.
3. `apps/cloudflared.yaml` ve `cloudflared/` commit'lenir.

Siteyi kapatmak için `cloudflared/deployment.yaml` içinde `replicas: 0` commit'lenir. Node'lar kapanınca da kapanır.

## Kaldırma

Load balancer açıksa önce `ClusterIP` commit'lenir ve silindiği görülür. Controller, Traefik'ten sonra silinir.

Önce uygulama, sonra ArgoCD. Tersi yapılırsa finalizer'ı işleyecek kimse kalmaz ve Application silinirken takılır.
En önce `root` silinir, yoksa silinen uygulamaları geri oluşturur. Operator'lar, yönettikleri kaynaklardan sonra silinir.

```
kubectl delete application root -n argocd
kubectl delete -f gitops/apps/online-boutique.yaml
kubectl delete -f gitops/apps/cloudflared.yaml
kubectl delete -f gitops/apps/policies.yaml
kubectl delete -f gitops/apps/traefik.yaml
kubectl delete -f gitops/apps/aws-load-balancer-controller.yaml
kubectl delete -f gitops/apps/tracing.yaml -f gitops/apps/logging.yaml -f gitops/apps/kube-prometheus-stack.yaml
kubectl delete -f gitops/apps/eck-operator.yaml
kubectl delete -f gitops/apps/cluster-autoscaler.yaml
kubectl delete -f gitops/apps/vault-secrets-operator.yaml -f gitops/apps/vault.yaml
kubectl delete -f gitops/apps/metrics-server.yaml
helm uninstall argocd -n argocd
```
