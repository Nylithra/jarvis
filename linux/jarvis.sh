#!/usr/bin/env bash
# Jarvis + Ultron başlatıcı (Linux). Menü kısayolları bunu çağırır.
#
#   linux/jarvis.sh            # = ac: sunucuyu (gerekirse) başlatır, Jarvis'i uygulama penceresinde açar
#   linux/jarvis.sh ultron     # Ultron'un Gözü (Karargâh)
#   linux/jarvis.sh savas      # Ultron · Savaş Modu
#   linux/jarvis.sh sunucu     # yalnızca sunucuyu başlat (pencere açmadan)
#   linux/jarvis.sh durdur     # sunucuyu kapat
#   linux/jarvis.sh durum      # çalışıyor mu, hangi beyin
#   linux/jarvis.sh derle      # arayüzü yeniden derle (git pull sonrası)
#   linux/jarvis.sh kayit      # sunucu kaydını izle
set -euo pipefail

KOK="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
DURUM_DIZIN="${XDG_STATE_HOME:-$HOME/.local/state}/jarvis"
PID_DOSYA="$DURUM_DIZIN/sunucu.pid"
KAYIT="$DURUM_DIZIN/sunucu.log"
mkdir -p "$DURUM_DIZIN"

PORT="$(grep -E '^PORT=[0-9]+' "$KOK/server/.env" 2>/dev/null | head -1 | cut -d= -f2 || true)"
PORT="${PORT:-8787}"
ADRES="http://localhost:$PORT"

bildir() { # masaüstü bildirimi (terminal yoksa da görünsün)
  echo "$*"
  command -v notify-send >/dev/null && notify-send -i "$KOK/web/public/icon-192.png" "Jarvis" "$*" 2>/dev/null || true
}
calisiyor() { curl -fs -o /dev/null --max-time 2 "$ADRES/api/beyin"; }
servis_var() { command -v systemctl >/dev/null && systemctl --user is-enabled jarvis.service >/dev/null 2>&1; }

derle() {
  cd "$KOK"
  [ -d server/node_modules ] && [ -d web/node_modules ] || npm run setup
  npm run build
}

sunucu_baslat() {
  calisiyor && return 0
  if [ ! -f "$KOK/web/dist/index.html" ]; then
    bildir "İlk açılış: arayüz derleniyor (1–2 dk)…"
    derle >>"$KAYIT" 2>&1 || { bildir "Derleme başarısız. Ayrıntı: $KAYIT"; exit 1; }
  fi
  if servis_var; then
    systemctl --user start jarvis.service
  else
    cd "$KOK/server"
    # setsid: kısayolu açan süreç kapansa da sunucu yaşar
    setsid nohup npm start >>"$KAYIT" 2>&1 < /dev/null &
    echo $! > "$PID_DOSYA"
  fi
  for _ in $(seq 1 60); do
    calisiyor && return 0
    sleep 0.5
  done
  bildir "Sunucu 30 sn içinde açılmadı. Ayrıntı: $KAYIT"
  exit 1
}

pencere_ac() { # Chrome/Chromium "uygulama penceresi" (adres çubuğu yok, başlık "Jarvis"); yoksa varsayılan tarayıcı
  local url="$1" t
  for t in google-chrome google-chrome-stable chromium chromium-browser brave-browser microsoft-edge; do
    if command -v "$t" >/dev/null; then
      # Mikrofon ve kamera localhost'ta (güvenli bağlam) izin ister; otomatik ses çalma için kullanıcı hareketi gerekmez
      setsid "$t" --app="$url" --autoplay-policy=no-user-gesture-required --start-maximized >/dev/null 2>&1 < /dev/null &
      return
    fi
  done
  xdg-open "$url" >/dev/null 2>&1 &
}

durdur() {
  if servis_var && systemctl --user is-active jarvis.service >/dev/null 2>&1; then
    systemctl --user stop jarvis.service
  fi
  if [ -f "$PID_DOSYA" ]; then
    local pid; pid="$(cat "$PID_DOSYA")"
    # npm → tsx → node: bütün süreç grubu
    kill -- "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null || true
    rm -f "$PID_DOSYA"
  fi
  # Elle başlatılmış kalıntı (port hâlâ doluysa)
  if calisiyor && command -v fuser >/dev/null; then fuser -k "$PORT/tcp" >/dev/null 2>&1 || true; fi
  bildir "Jarvis durduruldu."
}

case "${1:-ac}" in
  ac|jarvis) sunucu_baslat; pencere_ac "$ADRES/" ;;
  ultron|goz) sunucu_baslat; pencere_ac "$ADRES/?ultron=goz" ;;
  savas) sunucu_baslat; pencere_ac "$ADRES/?ultron=savas" ;;
  sunucu) sunucu_baslat; echo "Jarvis çalışıyor: $ADRES" ;;
  durdur|kapat) durdur ;;
  derle) derle; echo "Derlendi. Sunucu çalışıyorsa sayfayı yenile." ;;
  kayit|log)
    if servis_var; then journalctl --user -u jarvis -f; else tail -f "$KAYIT"; fi ;;
  durum)
    if calisiyor; then
      echo "Çalışıyor: $ADRES"
      curl -fs "$ADRES/api/beyin" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const a=JSON.parse(s).aktif;console.log(`Beyin: ${a.demo?"DEMO (anahtar yok)":a.ad} · sohbet ${a.modeller.chat||"-"} · görüntü ${a.modeller.vision||"-"} · ses tanıma ${a.modeller.stt||"tarayıcı"}`)})'
    else
      echo "Kapalı."
    fi ;;
  *) sed -n '2,12p' "$0"; exit 1 ;;
esac
