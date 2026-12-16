#!/usr/bin/env bash
# Jarvis + Ultron · Linux Mint (21/22, Ubuntu/Debian tabanlı dağıtımlar) tek komutla kurulum.
#
#   bash linux/kur.sh            # soru sorarak kurar (Groq anahtarı, adın, şehrin)
#   GROQ_API_KEY=gsk_... bash linux/kur.sh --evet   # soru sormadan
#
# Yaptıkları:
#   1. Sistem paketleri (apt): curl, git, ffmpeg (Ultron kayıt → MP4), wmctrl + xdotool + xset (Uzaktan güç),
#      Chromium (Chrome yoksa; Gündem Dedektifi ve uygulama penceresi için)
#   2. Node.js 22 (sistemdeki 20.19'dan eskiyse NodeSource deposundan)
#   3. npm bağımlılıkları + arayüzün derlenmesi (web/dist)
#   4. server/.env: beyin = Groq, anahtar, adın, Ultron şehri
#   5. Menüye kısayollar: Jarvis · Ultron'un Gözü · Ultron Savaş Modu  (+ istersen açılışta otomatik başlatma)
set -euo pipefail

KOK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVET=0
for a in "$@"; do
  case "$a" in
    --evet|-y) EVET=1 ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
  esac
done

mavi() { printf '\033[36m%s\033[0m\n' "$*"; }
yesil() { printf '\033[32m✓ %s\033[0m\n' "$*"; }
sari() { printf '\033[33m! %s\033[0m\n' "$*"; }
kirmizi() { printf '\033[31m✗ %s\033[0m\n' "$*"; }
sor() { # sor "Soru" varsayılan → $CEVAP
  local soru="$1" vars="${2:-}"
  if [ "$EVET" = 1 ]; then CEVAP="$vars"; return; fi
  read -r -p "$soru${vars:+ [$vars]}: " CEVAP || true
  CEVAP="${CEVAP:-$vars}"
}
evet_mi() { # evet_mi "Soru" (varsayılan evet)
  [ "$EVET" = 1 ] && return 0
  local c; read -r -p "$1 [E/h]: " c || true
  [[ ! "$c" =~ ^[hHnN] ]]
}

if [ "$(id -u)" = 0 ]; then
  kirmizi "Bu betiği root olarak değil, kendi kullanıcınla çalıştır (gerektiğinde sudo şifreni sorar)."
  exit 1
fi

mavi "━━━ Jarvis + Ultron · Linux Mint kurulumu ━━━"
if [ -r /etc/os-release ]; then
  . /etc/os-release
  echo "Sistem: ${PRETTY_NAME:-bilinmiyor}"
  if [[ "${ID:-} ${ID_LIKE:-}" != *ubuntu* && "${ID:-} ${ID_LIKE:-}" != *debian* ]]; then
    sari "Bu betik apt kullanan dağıtımlar (Linux Mint, Ubuntu, Debian) için yazıldı. Diğerlerinde paketleri elle kurman gerekebilir."
  fi
fi
if [ "${XDG_SESSION_TYPE:-}" = "wayland" ]; then
  sari "Wayland oturumu: Uzaktan güç (ekranı kapat/aç) çalışmaz. Linux Mint'te girişte 'Cinnamon' (X11) oturumunu seç."
fi

# ---------------------------------------------------------------- 1. Sistem paketleri
mavi "1/5 · Sistem paketleri"
if command -v apt-get >/dev/null; then
  PAKETLER=(curl ca-certificates git ffmpeg wmctrl xdotool x11-xserver-utils)
  if ! command -v google-chrome >/dev/null && ! command -v google-chrome-stable >/dev/null \
     && ! command -v chromium >/dev/null && ! command -v chromium-browser >/dev/null; then
    PAKETLER+=(chromium)
  fi
  sudo apt-get update -y
  # chromium bazı sürümlerde farklı adla/snap olarak gelir: bulunamazsa kurulum durmasın
  if ! sudo apt-get install -y "${PAKETLER[@]}"; then
    sari "Bazı paketler kurulamadı; chromium olmadan yeniden deneniyor."
    sudo apt-get install -y curl ca-certificates git ffmpeg wmctrl xdotool x11-xserver-utils
    sari "Chrome ya da Chromium kur: https://www.google.com/chrome/ (Gündem Dedektifi ve uygulama penceresi için önerilir)."
  fi
  yesil "Sistem paketleri hazır"
else
  sari "apt yok: curl, git, ffmpeg, wmctrl, xdotool, xset ve Chrome/Chromium'u kendin kur."
fi

# ---------------------------------------------------------------- 2. Node.js
mavi "2/5 · Node.js"
node_uygun() {
  command -v node >/dev/null || return 1
  node -e 'const [a,b]=process.versions.node.split(".").map(Number);process.exit(a>=23||(a===22&&b>=12)||(a===20&&b>=19)?0:1)'
}
if node_uygun; then
  yesil "Node.js $(node -v) uygun"
else
  echo "Node.js $(node -v 2>/dev/null || echo yok) eski ya da yok → Node.js 22 kuruluyor (NodeSource)"
  curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash -
  sudo apt-get install -y nodejs
  node_uygun || { kirmizi "Node.js 22 kurulamadı. https://nodejs.org adresinden 22 LTS'i kurup betiği yeniden çalıştır."; exit 1; }
  yesil "Node.js $(node -v) kuruldu"
fi

# ---------------------------------------------------------------- 3. Bağımlılıklar + derleme
mavi "3/5 · Bağımlılıklar ve derleme"
cd "$KOK"
npm run setup
npm run build
yesil "Arayüz derlendi (web/dist)"
# El Kontrolü modelleri (isteğe bağlı, ~8 MB): yoksa ilk açılışta Google'dan yüklenir
npm run -s el-modeli >/dev/null 2>&1 && yesil "El Kontrolü modelleri indirildi" || sari "El Kontrolü modelleri indirilemedi (sorun değil, ilk açılışta yüklenir)"

# ---------------------------------------------------------------- 4. .env: Groq
mavi "4/5 · Beyin: Groq"
ENV="$KOK/server/.env"
[ -f "$ENV" ] || cp "$KOK/server/.env.example" "$ENV"
mevcut() { grep -E "^$1=" "$ENV" | head -1 | cut -d= -f2- || true; }

ANAHTAR="${GROQ_API_KEY:-}"
if [ -z "$ANAHTAR" ] && [ "$(mevcut AI_PROVIDER)" = "groq" ] && [ -n "$(mevcut AI_API_KEY)" ]; then
  ANAHTAR="$(mevcut AI_API_KEY)"
  yesil "Kayıtlı Groq anahtarı kullanılacak (…${ANAHTAR: -4})"
fi
if [ -z "$ANAHTAR" ] && [ "$EVET" = 0 ]; then
  echo "Groq anahtarı: https://console.groq.com/keys → Create API Key (ücretsiz, kart istemez)."
  read -r -s -p "Groq API anahtarını yapıştır (gsk_…; boş = sonra uygulamadan gir): " ANAHTAR || true
  echo
fi
ANAHTAR="$(printf '%s' "$ANAHTAR" | tr -d '[:space:]')"

if [ -n "$ANAHTAR" ]; then
  KOD="$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $ANAHTAR" https://api.groq.com/openai/v1/models || echo 000)"
  case "$KOD" in
    200) yesil "Groq anahtarı çalışıyor" ;;
    401|403) kirmizi "Groq anahtarı geçersiz (HTTP $KOD). Yine de kaydediliyor; uygulamada Ayarlar → Beyin'den düzeltebilirsin." ;;
    *) sari "Groq'a ulaşılamadı (HTTP $KOD). Anahtar kaydediliyor; internet gelince çalışır." ;;
  esac
fi

sor "Jarvis sana nasıl hitap etsin (adın)" "$(mevcut USER_NAME)"; AD="$CEVAP"
sor "Ultron 'Çevremde ne var?' için şehir" "$(mevcut ULTRON_HOME_CITY || true)"; SEHIR="$CEVAP"
[ -z "$SEHIR" ] && SEHIR="İstanbul"

# Değerler ortam değişkeniyle aktarılır (özel karakterler .env'i bozmasın, komut satırında görünmesin)
J_ENV="$ENV" J_ANAHTAR="$ANAHTAR" J_AD="$AD" J_SEHIR="$SEHIR" node -e '
const fs = require("fs");
const p = process.env.J_ENV;
let s = fs.readFileSync(p, "utf8");
const set = (k, v) => {
  v = String(v).replace(/[\r\n]/g, " ");
  const re = new RegExp("^#?\\s*" + k + "=.*$", "m");
  s = re.test(s) ? s.replace(re, () => `${k}=${v}`) : s.trimEnd() + `\n${k}=${v}\n`;
};
if (process.env.J_ANAHTAR) { set("AI_PROVIDER", "groq"); set("AI_API_KEY", process.env.J_ANAHTAR); }
if (process.env.J_AD) set("USER_NAME", process.env.J_AD);
if (process.env.J_SEHIR) set("ULTRON_HOME_CITY", process.env.J_SEHIR);
fs.writeFileSync(p, s, { mode: 0o600 });
'
chmod 600 "$ENV"
yesil "server/.env güncellendi${ANAHTAR:+ (beyin: Groq)}"

# ---------------------------------------------------------------- 5. Kısayollar
mavi "5/5 · Menü kısayolları"
chmod +x "$KOK/linux/jarvis.sh"
UYG="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
mkdir -p "$UYG"
SIMGE="$KOK/web/public/icon-512.png"
kisayol() { # kisayol dosya ad aciklama mod
  cat > "$UYG/$1.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$2
Comment=$3
Exec="$KOK/linux/jarvis.sh" $4
Icon=$SIMGE
Terminal=false
Categories=Utility;
StartupNotify=true
EOF
  chmod +x "$UYG/$1.desktop"
}
kisayol jarvis "Jarvis" "Kişisel yapay zekâ asistanı" ac
kisayol jarvis-ultron "Ultron'un Gözü" "Ultron Karargâhı: dünyayı canlı izle" ultron
kisayol jarvis-savas "Ultron · Savaş Modu" "Ultron uyanır ve Jarvis'i ele geçirir (gösteri)" savas
kisayol jarvis-durdur "Jarvis'i Durdur" "Jarvis sunucusunu kapatır" durdur
command -v update-desktop-database >/dev/null && update-desktop-database "$UYG" >/dev/null 2>&1 || true
# Masaüstüne de Ultron kısayolu
MASAUSTU="$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Masaüstü")"
if [ -d "$MASAUSTU" ]; then
  cp "$UYG/jarvis-ultron.desktop" "$UYG/jarvis.desktop" "$MASAUSTU/" 2>/dev/null || true
  chmod +x "$MASAUSTU"/jarvis*.desktop 2>/dev/null || true
  # Cinnamon/Nemo: "güvenilir" işaretle (ilk tıklamada uyarı çıkmasın)
  command -v gio >/dev/null && for f in "$MASAUSTU"/jarvis*.desktop; do gio set "$f" metadata::trusted true 2>/dev/null || true; done
fi
yesil "Menüde: Jarvis · Ultron'un Gözü · Ultron · Savaş Modu · Jarvis'i Durdur"

if evet_mi "Bilgisayar açılınca Jarvis sunucusu arka planda kendiliğinden başlasın mı?"; then
  SERVIS="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
  mkdir -p "$SERVIS"
  NODE_DIZIN="$(dirname "$(command -v node)")"
  cat > "$SERVIS/jarvis.service" <<EOF
[Unit]
Description=Jarvis + Ultron sunucusu
After=network-online.target graphical-session.target

[Service]
Type=simple
WorkingDirectory=$KOK/server
Environment=PATH=$NODE_DIZIN:/usr/local/bin:/usr/bin:/bin
ExecStart=$(command -v npm) start
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
EOF
  # Uzaktan güç (xset/wmctrl) için servis masaüstü oturumunun DISPLAY'ini bilmeli (Mint oturum açılışında da aktarır)
  systemctl --user import-environment DISPLAY XAUTHORITY XDG_SESSION_TYPE 2>/dev/null || true
  systemctl --user daemon-reload
  "$KOK/linux/jarvis.sh" durdur >/dev/null 2>&1 || true
  if systemctl --user enable --now jarvis.service; then
    yesil "Otomatik başlatma açık (durum: systemctl --user status jarvis · kayıt: journalctl --user -u jarvis -f)"
  else
    sari "systemd kullanıcı servisi başlatılamadı; kısayollar yine de sunucuyu kendisi başlatır."
  fi
fi

echo
mavi "━━━ Kurulum bitti ━━━"
echo "Başlat:   menüden 'Jarvis' ya da 'Ultron'un Gözü'  ·  terminalden: linux/jarvis.sh ultron"
echo "Adres:    http://localhost:$(mevcut PORT | grep -E '^[0-9]+$' || echo 8787)"
echo "Komutlar: \"Ultron, dünyayı göster\" · \"Ultron uyan\" (Savaş Modu) · \"Jarvis'i geri getir\""
if [ -z "$ANAHTAR" ]; then sari "Groq anahtarı girilmedi: uygulama açılınca Beyin ekranından Groq'u seçip anahtarı yapıştır."; fi
echo "İsteğe bağlı ücretsiz anahtarlar (server/.env): NASA_FIRMS_MAP_KEY (yangınlar), WINDY_WEBCAMS_API_KEY (kameralar),"
echo "  ELEVENLABS_API_KEY (Ultron'un sesi; yoksa replikler altyazı olur), YOUTUBE_API_KEY (canlı kameralar)."
