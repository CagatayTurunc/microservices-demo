#!/bin/bash
# Vault'un ilk ayarları: secret deposu, Kubernetes girişi, uygulamanın okuma izni.
# Bir kez çalıştırılır, tekrar çalıştırmak zararsızdır. Token ekrana ya da dosyaya yazılmaz.
# Kullanım (repo kökünde): bash gitops/vault/setup.sh
set -euo pipefail

case "$(kubectl config current-context)" in
  */case-lab-cagatay-eks) ;;
  *) echo "HATA: yanlış cluster"; exit 1 ;;
esac

read -rsp "Vault root token: " TOKEN; echo

# Token komut satırında görünmesin diye pod'a stdin'den verilir. Sonraki stdin komuta kalır.
v() {
  { printf '%s\n' "$TOKEN"; [ -t 0 ] || cat; } |
    kubectl exec -i -n vault vault-0 -- sh -c \
      'read -r VAULT_TOKEN; export VAULT_TOKEN VAULT_ADDR=http://127.0.0.1:8200; exec vault "$@"' sh "$@"
}

# Not: aşağıda "grep -q" kullanılmıyor. İlk eşleşmede çıkıp vault'un çıktısını yarıda keser,
# pipefail bunu hata sayar ve "zaten var" kontrolü bazen yanlış sonuç verir.
v token lookup -format=json </dev/null >/dev/null || { echo "HATA: token geçersiz ya da Vault kilitli"; exit 1; }

echo "== 1. Kayıt: kim neye erişti, pod log'una yazılsın"
v audit list </dev/null 2>/dev/null | grep '^file/' >/dev/null || v audit enable file file_path=stdout </dev/null

echo "== 2. Secret deposu (kv, sürüm 2)"
v secrets list </dev/null | grep '^secret/' >/dev/null || v secrets enable -path=secret -version=2 kv </dev/null

echo "== 3. Kubernetes ile giriş"
v auth list </dev/null | grep '^kubernetes/' >/dev/null || v auth enable kubernetes </dev/null
v write auth/kubernetes/config kubernetes_host=https://kubernetes.default.svc </dev/null

echo "== 4. İzin: sadece frontend'in secret'ını okuyabilir"
v policy write online-boutique - <<'P'
path "secret/data/online-boutique/frontend" {
  capabilities = ["read"]
}
P

echo "== 5. Bu izni kim alabilir: online-boutique namespace'indeki frontend-vault"
v write auth/kubernetes/role/online-boutique \
  bound_service_account_names=frontend-vault \
  bound_service_account_namespaces=online-boutique \
  audience=vault token_policies=online-boutique token_ttl=1h </dev/null

echo "== 6. İlk değer (varsa dokunulmaz)"
v kv get secret/online-boutique/frontend </dev/null >/dev/null 2>&1 ||
  v kv put secret/online-boutique/frontend message="Bu mesaj Vault'tan geliyor" </dev/null

echo "== 7. Grafana: kendi secret'ını okuma izni ve rastgele ilk parola (varsa dokunulmaz)"
v policy write cluster-monitoring - <<'P'
path "secret/data/cluster-monitoring/grafana" {
  capabilities = ["read"]
}
P
v write auth/kubernetes/role/cluster-monitoring \
  bound_service_account_names=grafana-vault \
  bound_service_account_namespaces=cluster-monitoring \
  audience=vault token_policies=cluster-monitoring token_ttl=1h </dev/null
v kv get secret/cluster-monitoring/grafana </dev/null >/dev/null 2>&1 ||
  printf '{"admin-user":"admin","admin-password":"%s"}' "$(openssl rand -base64 24)" |
    v kv put secret/cluster-monitoring/grafana -

echo "== 8. Loglar: Fluent Bit'in Elasticsearch kullanıcısı, rastgele parola (varsa dokunulmaz)"
v policy write cluster-logging - <<'P'
path "secret/data/cluster-logging/fluent-bit" {
  capabilities = ["read"]
}
P
v write auth/kubernetes/role/cluster-logging \
  bound_service_account_names=logging-vault \
  bound_service_account_namespaces=cluster-logging \
  audience=vault token_policies=cluster-logging token_ttl=1h </dev/null
v kv get secret/cluster-logging/fluent-bit </dev/null >/dev/null 2>&1 ||
  printf '{"username":"fluent-bit","roles":"fluent_bit","password":"%s"}' "$(openssl rand -hex 24)" |
    v kv put secret/cluster-logging/fluent-bit -

echo "== 9. Cloudflare Tunnel: token'ı okuma izni (token'ın kendisi ayrıca konur, bkz. gitops/README.md)"
v policy write cloudflared - <<'P'
path "secret/data/cloudflared/tunnel" {
  capabilities = ["read"]
}
P
v write auth/kubernetes/role/cloudflared \
  bound_service_account_names=cloudflared-vault \
  bound_service_account_namespaces=cloudflared \
  audience=vault token_policies=cloudflared token_ttl=1h </dev/null

echo "Tamam"
