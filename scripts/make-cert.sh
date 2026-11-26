#!/bin/bash
# Einmalig: selbstsigniertes Codesigning-Zertifikat 'Stapelwart lokal' im Anmelde-Schlüsselbund.
# Hält die Signatur über Neubauten stabil, damit die Bedienungshilfen-Freigabe erhalten bleibt.
# Das Vertrauen für Codesigning zu setzen, zeigt einen Passwortdialog von macOS.
# Wiederholbar: ein schon importiertes, aber noch nicht vertrautes Zertifikat wird weiterverwendet.
set -euo pipefail
CN='Stapelwart lokal'
KC=$HOME/Library/Keychains/login.keychain-db

if security find-identity -v -p codesigning | grep -q "\"$CN\""; then
  echo "Zertifikat '$CN' ist bereits gültig"; exit 0
fi

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

if ! security find-identity -p codesigning | grep -q "\"$CN\""; then
  cat >"$T/cfg" <<C
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$CN
[ext]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
basicConstraints=critical,CA:false
C
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$T/k.pem" -out "$T/c.pem" -days 3650 -config "$T/cfg" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$T/k.pem" -in "$T/c.pem" -out "$T/s.p12" -passout pass:stapelwart -name "$CN"
  security import "$T/s.p12" -k "$KC" -P stapelwart -T /usr/bin/codesign >/dev/null
  echo "Zertifikat '$CN' importiert"
fi

# Vertrauen für Codesigning setzen (Passwortdialog), dann mit einer Probesignatur prüfen
security find-certificate -c "$CN" -p "$KC" >"$T/c.pem"
security add-trusted-cert -p codeSign -k "$KC" "$T/c.pem"
echo 'int main(){return 0;}' >"$T/t.c"; cc -o "$T/t" "$T/t.c"
codesign -s "$CN" "$T/t"
echo "Zertifikat '$CN' bereit"
