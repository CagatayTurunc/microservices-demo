#!/bin/bash
# HPA yük testi: ölçer, yük verir, yükü kaldırır, sonucu dosyaya yazar.
# Çalıştırma (repo kökünde): caffeinate -i bash gitops/demo/hpa-demo.sh
# Sonuç: hpa-sonuc.txt (commit'lenmez)

NS=online-boutique
OUT=hpa-sonuc.txt
LOAD_SECONDS=${LOAD_SECONDS:-240}     # yükün süresi
MAX_COOLDOWN=${MAX_COOLDOWN:-600}     # küçülmeyi en fazla bu kadar bekle
STEP=${STEP:-10}                      # ölçüm aralığı

exec > >(tee "$OUT") 2>&1
START=$(date +%s)
elapsed() { echo $(( $(date +%s) - START )); }
k() { kubectl --request-timeout=20s -n "$NS" "$@"; }

cleanup() { k delete pod hpa-load --ignore-not-found --wait=false >/dev/null 2>&1; }
trap cleanup EXIT
trap 'exit 130' INT TERM

echo "== HPA testi, $(date '+%Y-%m-%d %H:%M:%S')"

CTX=$(kubectl config current-context)
case "$CTX" in
  */case-lab-cagatay-eks) echo "cluster: $CTX" ;;
  *) echo "HATA: yanlış cluster ($CTX), test yapılmadı"; exit 1 ;;
esac
if ! k get hpa frontend; then
  echo "HATA: HPA okunamadı. AWS girişinin süresi dolmuş olabilir: aws sso login --profile kloialabs"
  exit 1
fi

hpa_cpu() { k get hpa frontend -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}'; }
if [ -z "$(hpa_cpu)" ]; then
  echo "HATA: CPU ölçümü yok (metrics-server?), test yapılmadı"
  k describe hpa frontend
  exit 1
fi

echo; echo "== Başlangıç"
kubectl get nodes
kubectl top nodes
k get deployment frontend -o wide

sample() { # $1: aşama
  CPU=$(hpa_cpu)
  REP=$(k get hpa frontend -o jsonpath='{.status.currentReplicas}')
  WANT=$(k get hpa frontend -o jsonpath='{.status.desiredReplicas}')
  READY=$(k get deployment frontend -o jsonpath='{.status.readyReplicas}')
  echo "OLCUM,$(elapsed),$1,${CPU:-yok},${REP:-0},${WANT:-0},${READY:-0}"
}

echo; echo "== Ölçümler: saniye, aşama, CPU yüzdesi, pod, istenen pod, hazır pod"
END=$(( $(elapsed) + 30 ))
while [ "$(elapsed)" -lt "$END" ]; do sample once; sleep "$STEP"; done

# 8 ziyaretçi sürekli istek atar. Script ölse bile pod 15 dakikada kendiliğinden biter.
echo "OLAY,$(elapsed),yük başladı"
if ! k run hpa-load --image=busybox:1.38.0 --restart=Never \
  --overrides='{"spec":{"activeDeadlineSeconds":900}}' -- sh -c '
  for w in 1 2 3 4 5 6 7 8; do (
    ok=0; fail=0
    while true; do
      if wget -q -T 5 -O /dev/null http://frontend; then ok=$((ok+1)); else fail=$((fail+1)); fi
      [ $(( (ok+fail) % 50 )) -eq 0 ] && echo "w$w $ok $fail"
    done ) & done; wait'; then
  echo "HATA: yük pod'u açılamadı"; exit 1
fi
END=$(( $(elapsed) + LOAD_SECONDS ))
while [ "$(elapsed)" -lt "$END" ]; do sample yuk; sleep "$STEP"; done

echo; echo "== Yük altında"
k get pods -l app=frontend -o wide
k top pods -l app=frontend
echo "ISTEKLER başarılı/başarısız: $(k logs hpa-load --tail=2000 | awk '/^w[0-9]/{o[$1]=$2;f[$1]=$3} END{for(i in o){a+=o[i];b+=f[i]} print a+0"/"b+0}')"

echo "OLAY,$(elapsed),yük bitti"
cleanup
END=$(( $(elapsed) + MAX_COOLDOWN ))
while [ "$(elapsed)" -lt "$END" ]; do
  sample sonra
  [ "${REP:-0}" = "1" ] && [ "${WANT:-0}" = "1" ] && break
  sleep "$STEP"
done

echo; echo "== HPA'nın kendi kaydı"
k describe hpa frontend
echo; echo "== BITTI, $(date '+%H:%M:%S'), toplam $(elapsed) sn"
