// Uzaktan Güç (Jarvis Bekleme Modu): bilgisayarın EKRANI kapanır, sistem açık kalır.
// macOS: caffeinate / pmset / open -a · Linux (Mint Cinnamon, X11): systemd-inhibit / xset dpms / wmctrl (ya da xdotool).
// (Aşağıdaki açıklama macOS için; Linux'ta karşılıkları aynı işi görür.) Mac'te sunucu yaşadıkça `caffeinate -i`
// sistem uykusunu engeller (ekran uykusunu engellemez); böylece ekran kapalıyken de sunucu ve Mac'teki Jarvis sayfası
// tabletten gelen komutu alır. Açmak = ekranı uyandır + tarayıcıyı öne getir + (index.ts'te) uyanışı yayınla.
// Kapsam dışı: tam kapatma ve sistem uykusundan uyandırma (Wake-on-LAN): README "Uzaktan Güç".
// Güvenlik: tüm komutlar execFile ile, sabit argümanlarla; istemciden gelen hiçbir metin komuta girmez. sudo yok.
import { execFile as nodeExecFile, spawn as nodeSpawn, type ChildProcess } from 'node:child_process';

export type Calistir = (dosya: string, argumanlar: string[]) => Promise<{ stdout: string }>;
export type Baslat = (dosya: string, argumanlar: string[]) => Pick<ChildProcess, 'on' | 'kill' | 'pid'>;

const varsayilanCalistir: Calistir = (dosya, argumanlar) =>
  new Promise((ok, no) => nodeExecFile(dosya, argumanlar, { timeout: 6000 }, (e, stdout) => (e ? no(e) : ok({ stdout: String(stdout) }))));
const varsayilanBaslat: Baslat = (dosya, argumanlar) => nodeSpawn(dosya, argumanlar, { stdio: 'ignore' });

/**
 * Tarayıcı adı yalnızca .env'den gelir; yine de güvenli karakterlerle sınırlı.
 * macOS'ta uygulama adı (open -a), Linux'ta öne getirilecek pencerenin başlığında geçen metin (wmctrl -a):
 * Jarvis sekmesi açıkken pencere başlığı "Jarvis – Google Chrome" olduğundan varsayılan "Jarvis".
 */
export function tarayiciAdi(env: string | undefined, platform: string = 'darwin'): string {
  const ad = (env || '').trim();
  return /^[\w .()-]{1,40}$/.test(ad) ? ad : platform === 'linux' ? 'Jarvis' : 'Google Chrome';
}

/** Linux ekran koruyucu süresi: gsettings çıktısı "uint32 600" → 600 */
export const gsettingsSayi = (s: string): number | null => {
  const m = s.trim().match(/(\d+)\s*$/);
  return m ? Number(m[1]) : null;
};

export class GucDenetleyici {
  readonly destekli: boolean;
  readonly nedenDevreDisi: string | null;
  private calistir: Calistir;
  private baslatFn: Baslat;
  private uyanik: Pick<ChildProcess, 'on' | 'kill' | 'pid'> | null = null;
  private kapaniyor = false;
  private yenidenSayac = 0;
  private istenen = false;
  readonly tarayici: string;
  readonly platform: string;
  private get linux() { return this.platform === 'linux'; }

  constructor(o: { platform?: string; calistir?: Calistir; baslat?: Baslat; tarayici?: string; wayland?: boolean } = {}) {
    const platform = o.platform ?? process.platform;
    this.platform = platform;
    // Wayland'da xset/wmctrl çalışmaz; Linux Mint'in Cinnamon oturumu varsayılan olarak X11'dir
    const wayland = o.wayland ?? (process.env.XDG_SESSION_TYPE === 'wayland');
    this.destekli = platform === 'darwin' || (platform === 'linux' && !wayland);
    this.nedenDevreDisi = this.destekli ? null
      : platform === 'linux' ? 'Uzaktan güç Linux\'ta X11 oturumu ister (Wayland oturumunda ekran komutları çalışmaz). Girişte "Cinnamon" (X11) oturumunu seçin.'
      : `Uzaktan güç yalnızca macOS ve Linux'ta çalışır (bu sistem: ${platform}).`;
    this.calistir = o.calistir ?? varsayilanCalistir;
    this.baslatFn = o.baslat ?? varsayilanBaslat;
    this.tarayici = tarayiciAdi(o.tarayici ?? process.env.JARVIS_BROWSER, platform);
  }

  /** Sistem uykusunu engelle (macOS `caffeinate -i`, Linux `systemd-inhibit`): süreç ölürse yeniden başlar, sunucu kapanınca öldürülür */
  uykuyuEngelle() {
    if (!this.destekli || this.uyanik || this.kapaniyor) return;
    this.istenen = true;
    // -w / tail --pid: sunucu süreci ölünce engel de kendiliğinden biter (sunucu çökse bile bilgisayar uykusuz kalmaz)
    const p = this.linux
      ? this.baslatFn('systemd-inhibit', ['--what=sleep', '--who=Jarvis', '--why=Uzaktan güç: tabletten gelen komut beklenir', '--mode=block',
        'tail', `--pid=${process.pid}`, '-f', '/dev/null'])
      : this.baslatFn('/usr/bin/caffeinate', ['-i', '-w', String(process.pid)]);
    this.uyanik = p;
    p.on('exit', () => {
      if (this.uyanik !== p) return;
      this.uyanik = null;
      if (this.kapaniyor || !this.istenen) return;
      this.yenidenSayac++;
      console.warn(`[guc] caffeinate durdu; yeniden başlatılıyor (${this.yenidenSayac})`);
      setTimeout(() => this.uykuyuEngelle(), Math.min(10_000, 500 * this.yenidenSayac));
    });
    p.on('error', e => console.warn('[guc] caffeinate başlatılamadı:', (e as Error).message));
  }
  /** Uzaktan güç kapatılınca: Mac yeniden normal uyuyabilsin */
  uykuEngeliKaldir() {
    this.istenen = false;
    const p = this.uyanik;
    this.uyanik = null;
    try { p?.kill(); } catch { /* yok say */ }
  }
  get uykuEngelliMi() { return !!this.uyanik; }
  kapat() {
    this.kapaniyor = true;
    try { this.uyanik?.kill(); } catch { /* yok say */ }
    this.uyanik = null;
  }

  /** Kapak kapalı mı? (dizüstü; masaüstünde bilgi yoksa false) */
  async kapakKapaliMi(): Promise<boolean> {
    if (!this.destekli) return false;
    if (this.linux) {
      try {
        const { stdout } = await this.calistir('/bin/sh', ['-c', 'cat /proc/acpi/button/lid/*/state 2>/dev/null']);
        return /closed/i.test(stdout);
      } catch { return false; }
    }
    try {
      const { stdout } = await this.calistir('/usr/sbin/ioreg', ['-r', '-k', 'AppleClamshellState', '-d', '4']);
      return /"AppleClamshellState"\s*=\s*Yes/.test(stdout);
    } catch { return false; }
  }

  async ekraniKapat(): Promise<number> {
    if (!this.destekli) throw new Error(this.nedenDevreDisi!);
    const t0 = Date.now();
    if (this.linux) await this.calistir('xset', ['dpms', 'force', 'off']);
    else await this.calistir('/usr/bin/pmset', ['displaysleepnow']);
    return Date.now() - t0;
  }

  /** Ekranı uyandırır ve Jarvis'in açık olduğu tarayıcıyı öne getirir. Kapak kapalıysa hata. */
  async ekraniAc(): Promise<{ uyandirmaMs: number; oneGetirmeMs: number }> {
    if (!this.destekli) throw new Error(this.nedenDevreDisi!);
    if (await this.kapakKapaliMi()) throw new Error(this.linux ? 'Dizüstünün kapağı kapalı: ekran uyandırılamaz' : "Mac'in kapağı kapalı: ekran uyandırılamaz");
    const t0 = Date.now();
    if (this.linux) {
      // Ekranı aç + ekran koruyucu sayacını sıfırla; sonra Jarvis penceresini öne getir (wmctrl yoksa xdotool)
      await this.calistir('xset', ['dpms', 'force', 'on']).catch(e => console.warn('[guc] xset dpms force on:', (e as Error).message));
      await this.calistir('xset', ['s', 'reset']).catch(() => {});
      const uyandirmaMs = Date.now() - t0;
      const t1 = Date.now();
      await this.calistir('wmctrl', ['-a', this.tarayici])
        .catch(() => this.calistir('xdotool', ['search', '--onlyvisible', '--name', this.tarayici, 'windowactivate']))
        .catch(e => console.warn(`[guc] "${this.tarayici}" penceresi öne getirilemedi (wmctrl/xdotool kurulu mu?):`, (e as Error).message));
      return { uyandirmaMs, oneGetirmeMs: Date.now() - t1 };
    }
    // -u: "kullanıcı etkin" iddiası ekranı hemen uyandırır; -t 3: 3 sn sonra kendiliğinden biter (beklemeyiz)
    const u = this.baslatFn('/usr/bin/caffeinate', ['-u', '-t', '3']);
    u.on('error', () => { /* yok say */ });
    const uyandirmaMs = Date.now() - t0;
    const t1 = Date.now();
    // `open -a` uygulamayı öne getirir (osascript'in Otomasyon izni istemesine gerek kalmaz)
    await this.calistir('/usr/bin/open', ['-a', this.tarayici]).catch(e => console.warn(`[guc] ${this.tarayici} öne getirilemedi:`, (e as Error).message));
    return { uyandirmaMs, oneGetirmeMs: Date.now() - t1 };
  }

  /** Ekran koruyucu süresi (sn; 0 = hiçbir zaman). Okunamazsa null. */
  async ekranKoruyucuSuresi(): Promise<number | null> {
    if (!this.destekli) return null;
    if (this.linux) {
      // Cinnamon (Linux Mint), yoksa GNOME anahtarı
      for (const sema of ['org.cinnamon.desktop.session', 'org.gnome.desktop.session']) {
        try {
          const n = gsettingsSayi((await this.calistir('gsettings', ['get', sema, 'idle-delay'])).stdout);
          if (n !== null) return n;
        } catch { /* sonraki şema */ }
      }
      return null;
    }
    try {
      const { stdout } = await this.calistir('/usr/bin/defaults', ['-currentHost', 'read', 'com.apple.screensaver', 'idleTime']);
      const n = Number(stdout.trim());
      return Number.isFinite(n) ? n : null;
    } catch { return null; } // anahtar yoksa varsayılan (20 dk) geçerlidir: null → uyarı
  }
}

// ---------------------------------------------------------------- Komut ve onay takibi

export type GucEylem = 'ac' | 'kapat';
export type GucDurum = 'uyandiriliyor' | 'acildi' | 'yanit-yok' | 'kapatiliyor' | 'kapatildi' | 'hata';
export interface GucOlay { type: 'guc-durum'; id: string; eylem: GucEylem; durum: GucDurum; sureMs?: number; neden?: string; kaynak: string }

/**
 * 'ac' isteklerinin onayını bekler: masaüstü sayfası wake olayını görünürken aldığında onay gönderir.
 * zamanAsimiMs içinde onay gelmezse 'yanit-yok' ve tahmini neden yayınlanır.
 */
export class OnayTakibi {
  private bekleyen = new Map<string, { t0: number; kaynak: string; zamanlayici: ReturnType<typeof setTimeout> }>();
  sonSureMs: number | null = null;
  sonDurum: GucDurum | null = null;
  constructor(
    private yayinla: (o: GucOlay) => void,
    private neden: () => string,
    private zamanAsimiMs = 4000,
    private simdi: () => number = Date.now,
    private zamanla: (f: () => void, ms: number) => ReturnType<typeof setTimeout> = setTimeout,
    private iptal: (z: ReturnType<typeof setTimeout>) => void = clearTimeout,
  ) {}

  basla(id: string, kaynak: string, t0 = this.simdi()) {
    const zamanlayici = this.zamanla(() => {
      if (!this.bekleyen.delete(id)) return;
      this.sonDurum = 'yanit-yok';
      const neden = this.neden();
      console.log(`[guc] ac · masaüstü ${this.zamanAsimiMs} ms içinde onay vermedi · ${neden}`);
      this.yayinla({ type: 'guc-durum', id, eylem: 'ac', durum: 'yanit-yok', neden, kaynak });
    }, this.zamanAsimiMs);
    this.bekleyen.set(id, { t0, kaynak, zamanlayici });
  }

  /** Masaüstü onayı; bilinmeyen ya da süresi geçmiş kimlik → false */
  onayla(id: string): boolean {
    const b = this.bekleyen.get(id);
    if (!b) return false;
    this.iptal(b.zamanlayici);
    this.bekleyen.delete(id);
    const sureMs = this.simdi() - b.t0;
    this.sonSureMs = sureMs;
    this.sonDurum = 'acildi';
    console.log(`[guc] ac · masaüstü onayı ${sureMs} ms`);
    this.yayinla({ type: 'guc-durum', id, eylem: 'ac', durum: 'acildi', sureMs, kaynak: b.kaynak });
    return true;
  }
  get bekleyenSayisi() { return this.bekleyen.size; }
}

/** Basit hız sınırı: pencerede en fazla n istek */
export class HizSiniri {
  private zamanlar: number[] = [];
  constructor(private n = 10, private pencereMs = 60_000, private simdi: () => number = Date.now) {}
  izinVer(): boolean {
    const t = this.simdi();
    this.zamanlar = this.zamanlar.filter(x => t - x < this.pencereMs);
    if (this.zamanlar.length >= this.n) return false;
    this.zamanlar.push(t);
    return true;
  }
}
