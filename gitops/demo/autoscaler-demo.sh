#!/bin/bash
# Cluster Autoscaler testi: sığmayan pod'lar açar, yeni node'u ve sonra kapanmasını ölçer.
# Çalıştırma (repo kökünde): caffeinate -i bash gitops/demo/autoscaler-demo.sh
# Sonuç: /tmp/autoscaler-sonuc.txt

NS=autoscaler-demo
OUT=/tmp/autoscaler-sonuc.txt
PODS=${PODS:-4}               # her biri 500m CPU ister, iki node'daki boş yere sığmaz
MAX_UP=${MAX_UP:-420}         # yeni node'u en fazla bu kadar bekle (sn)
MAX_DOWN=${MAX_DOWN:-900}     # node'un kapanmasını en fazla bu kadar bekle (sn)

exec > >(tee "$OUT") 2>&1
START=$(date +%s)
elapsed() { echo $(( $(date +%s) - START )); }
k() { kubectl --request-timeout=20s "$@"; }
ready_nodes() { k get nodes --no-headers 2>/dev/null | awk '$2=="Ready"' | wc -l | tr -d ' '; }
all_nodes() { k get nodes --no-headers 2>/dev/null | wc -l | tr -d ' '; }
pods() { k get pods -n "$NS" --field-selector="status.phase=$1" --no-headers 2>/dev/null | wc -l | tr -d ' '; }
sample() { echo "OLCUM,$(elapsed),$1,hazır node $(ready_nodes),çalışan pod $(pods Running),bekleyen pod $(pods Pending)"; }

cleanup() { k delete namespace "$NS" --ignore-not-found --wait=false >/dev/null 2>&1; }
trap cleanup EXIT
trap 'exit 130' INT TERM

CTX=$(kubectl config current-context)
case "$CTX" in
  */case-lab-cagatay-eks) echo "cluster: $CTX" ;;
  *) echo "HATA: yanlış cluster ($CTX), test yapılmadı"; exit 1 ;;
esac
if ! k rollout status deploy/cluster-autoscaler -n kube-system --timeout=15s; then
  echo "HATA: cluster-autoscaler çalışmıyor, test yapılmadı"; exit 1
fi

BEFORE=$(all_nodes)
echo; echo "== Başlangıç, $BEFORE node"
k get nodes

echo; echo "== $PODS pod açılıyor"
k create namespace "$NS" || exit 1
k apply -n "$NS" -f - <<YAML || exit 1
apiVersion: apps/v1
kind: Deployment
metadata:
  name: yer-kaplayan
spec:
  replicas: $PODS
  selector:
    matchLabels: {app: yer-kaplayan}
  template:
    metadata:
      labels: {app: yer-kaplayan}
    spec:
      terminationGracePeriodSeconds: 0
      containers:
        - name: pause
          image: registry.k8s.io/pause:3.10
          resources:
            requests: {cpu: 500m, memory: 64Mi}
YAML

UP=hayir
while [ "$(elapsed)" -lt "$MAX_UP" ]; do
  sample buyume
  if [ "$(ready_nodes)" -gt "$BEFORE" ] && [ "$(pods Running)" = "$PODS" ]; then UP=evet; break; fi
  sleep 10
done
echo "OLAY,$(elapsed),yeni node açıldı ve bütün pod'lar çalışıyor: $UP"
k get nodes
k get events -n "$NS" --field-selector reason=TriggeredScaleUp
k get pods -n "$NS" -o wide

if [ "$UP" = hayir ]; then
  echo "== Node açılmadı, autoscaler kaydı:"
  k logs -n kube-system deploy/cluster-autoscaler --tail=200 | grep -iE "denied|error|failed|scale.?up" | tail -20
  exit 1
fi

echo; echo "== Pod'lar siliniyor"
cleanup
DOWN_START=$(elapsed)
DOWN=hayir
while [ $(( $(elapsed) - DOWN_START )) -lt "$MAX_DOWN" ]; do
  sample kuculme
  if [ "$(all_nodes)" -gt 0 ] && [ "$(all_nodes)" -le "$BEFORE" ]; then DOWN=evet; break; fi
  sleep 15
done
echo "OLAY,$(elapsed),fazla node kapandı: $DOWN ($(( $(elapsed) - DOWN_START )) sn)"
k get nodes
