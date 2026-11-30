# ddesktop — tasarım belgesi

2026-11-30 · Yusuf Ali Karaca (ddawnlll)

## Özet

ddesktop, tek süreçli ve tek thread'li bir Wayland masaüstü: compositor, pencere yöneticisi, bar, duvar kâğıdı, launcher, ayarlar, kilit ekranı ve bildirimler aynı programda, aynı sahnede çizilir. Hedef, istemci yokken boşta **Private Dirty ≤ 6 MiB, PSS ≤ 10 MiB, RSS ≤ 16 MiB** (Mesa, AMD/Intel; NVIDIA ayrı raporlanır).

Üç karar her şeyi belirliyor:

1. **labwc'yi Goose'a çevirmiyoruz.** labwc'nin büyük kısmını hiç yazmıyoruz: XML, Cairo, Pango, GLib, panel protokolleri, ayrı bar süreci.
2. **Goose C'den callback alamaz, bu yüzden kontrol ters çevrilir.** C tarafı ("zar") olayları düz bir halkaya yazar; Goose çekirdeği halkayı boşaltır, kararı verir, bir çizim listesi geri verir. C konuşur, Goose düşünür.
3. **16 MiB bir sonuç değil, bir sınır.** Her sürümde aynı betikle ölçülür; bütçeyi aşan değişiklik girmez.

İstemcilerin shm buffer'ları compositor'un RSS'ine de girer ama istemcinin belleğidir; bu yüzden her ölçüm onları ayrı satırda gösterir.

## labwc RAM'i nereye harcıyor

103 MB RSS'nin büyük bölümü büyük ihtimalle labwc'nin "hatası" değil. RSS, paylaşılan kütüphane sayfalarını ve istemcilerin buffer'larını tam olarak sayar; PSS onları paylaşanlar arasında böler. labwc için elimizde yalnızca RSS var, bar için ise RSS 10,3 / PSS 2,6 MB. İlk iş, labwc'yi aynı üç metrikle ölçmek.

labwc'nin `meson.build` dosyasında zorunlu bağımlılıklar: wlroots 0.20 (statik), wayland-server, xkbcommon, libxml2, GLib, Cairo, PangoCairo, pixman, libpng. Opsiyoneller: librsvg (SVG ikonlar), libsfdo (ikon temaları), Xwayland + xcb. [kaynak](https://github.com/labwc/labwc/blob/master/meson.build)

Aşağıdaki tablo hipotezleri, güçlerine göre sıralı veriyor. Hiçbiri ölçülmeden pazarlama malzemesi olmaz.

| Kaynak | Neden RSS'e girer | labwc'ye özgü mü | Nasıl doğrulanır |
| --- | --- | --- | --- |
| GPU sürücüsü (Mesa: libgallium, varsa libLLVM, libEGL/GLES) | Dokunulan kod sayfaları RssFile'a girer; relocation ile kirlenen sayfalar private dirty olur | Hayır, her GL compositor'da var | `WLR_RENDERER=gles2`, `vulkan`, `pixman` ile aynı senaryoyu karşılaştır; `pmap -x` satırları |
| İstemcilerin `wl_shm` havuzları | Compositor her shm istemcisinin havuzunu kendine mmap eder; 1440p tam ekran tek buffer 14,06 MiB | Hayır, istemcinin belleği | `/proc/PID/status` içindeki `RssShmem`; smaps'te `wl_shm`/memfd satırları |
| Cairo + Pango + HarfBuzz + Fontconfig + GLib | Başlık ve menü metni için; fontconfig önbellek mmap'i ve yapılandırma ayrıştırma heap'i | Evet | `ldd \| wc -l`, `heaptrack labwc` |
| Başlık çubuğu ve menü buffer'ları | Metin Cairo ile CPU buffer'ına çizilir, sahnede tutulur, ölçek başına çoğalabilir (kaynak kodda doğrulanmalı) | Evet, tasarım tercihi | 1 ve 30 pencereyle Private Dirty farkı |
| XCursor teması | wlroots imleç yöneticisi bir boyuttaki temayı toptan yükler, ölçek başına (doğrulanmalı) | wlroots'a özgü | `XCURSOR_SIZE=24` ve `48` ile fark |
| libxml2, librsvg | `rc.xml`/`menu.xml` ayrıştırma, SVG ikonlar | Evet | `ldd`, heaptrack |
| glibc malloc parçalanması, sürücü thread arenaları | Mesa iç thread'ler açar; her thread ayrı malloc arenası alabilir | Genel | `MALLOC_ARENA_MAX=1` ile tekrar ölç |

Mesa 26.0'dan beri radeonsi varsayılan olarak ACO derleyicisini kullanıyor; LLVM yine de linkli olabilir, bu dağıtımın derlemesine bağlı.

### ChatGPT taslağında düzeltilecekler

- **Elma ile armut.** labwc'nin 103 MB RSS'i bar'ın 2,6 MB PSS'iyle kıyaslanıyor. Ya hep RSS ya hep PSS.
- **Bütçe rakamları ölçümsüz.** "Sürücü 8 MiB", "native kütüphaneler 1 MiB" tahmin. Sürücü maliyeti GPU'ya ve renderer'a göre katlarca oynar; bu yüzden hedef üç metrikle tanımlanıyor ve Faz 0 ölçümüyle kesinleşiyor.
- **Goose'un en önemli kısıtı atlanmış.** Goose'ta fonksiyon işaretçisi yok, fonksiyon değerleri kaçamaz; C'den Goose'a callback tanımlanmamış. libwayland-server ve wlroots ise baştan sona listener ile çalışır. Mimarinin şeklini bu belirler. [kaynak](https://aardappel.github.io/goose/)
- **Thread maliyeti.** Thread'li Goose programları `goose build` ister, çünkü TinyCC thread-local storage yerleştiremez. Tek thread, TCC ile saniyenin altında derleme de demek.
- **Eksik deney.** Dört deneyin yanına beşinci eklenmeli: aynı minimal compositor'da gles2, vulkan ve pixman renderer karşılaştırması. Büyük ihtimalle en büyük tek kalem burada.
- **Tek sürecin bedeli tartışılmamış.** Compositor çökerse bütün istemciler ölür. Bar ayrı süreçken barın çökmesi masaüstünü götürmezdi; artık götürür. Riskler bölümüne bak.
- **İsim.** "pu/su" yerine ddesktop.

## Daha az RAM yiyen compositor'lar nasıl çalışıyor

Küçük compositor'lar daha akıllı kod yazmıyor; daha az şey yüklüyor. tinywl ve dwl gibi wlroots tabanlılar metin çizmez, dekorasyon çizmez, menü taşımaz; bu yüzden Pango/Cairo/Fontconfig yığını hiç yüklenmez ve geriye esas olarak sürücü kalır. Karşılaştırılabilir PSS ölçümleri yayınlanmış değil; bu yüzden rakam vermiyorum, kendimiz ölçüyoruz.

| Teknik | Ne kazandırır | ddesktop'ta |
| --- | --- | --- |
| Metin yığını yok ya da FreeType doğrudan | Pango, HarfBuzz, Fontconfig, GLib hiç yüklenmez | bar'daki gibi: sabit font yolları, sınırlı glif atlası; HarfBuzz yalnızca karmaşık yazı gelirse `dlopen` |
| Dekorasyon buffer'ı yok | Pencere başına CPU buffer'ı yok | Başlık çubuğu, kenar, butonlar shader ile prosedürel; başlık metni atlastan |
| Tek event loop, sabit zamanlayıcı yok | Boşta sıfır uyanma | Tek `poll()`, saat dakika sınırında; hasar yoksa çizim yok |
| Xwayland tembel | X11 istemcisi yoksa X sunucusu yok | İlk X bağlantısında başlat, son X istemcisinden 30 sn sonra kapat |
| Doğrudan scanout | Tam ekran oyunda kompozisyon yok | Tek opak tam ekran istemci + uygun dmabuf → buffer'ı doğrudan ekrana ver |
| Renderer seçimi | GL yolu Mesa'nın gallium sürücüsünü, Vulkan yolu yalnızca Vulkan sürücüsünü yükler | Faz 0'da ölç, ucuz olanı seç |
| Tembel imleç | Tema toptan yüklenmez | Yerleşik 8 imleç şekli, bir kez 64×64 imleç düzlemine çizilir (16 KiB); istemci kendi imlecini verirse onu göster |

## Mimari: tek süreç, tek thread, iki katman

ddesktop bir süreç, bir thread ve bir `poll()` çağrısıdır. İçinde iki katman var ve aralarında yalnızca iki dar kanal: olay halkası (C'den Goose'a) ve çizim listesi (Goose'tan C'ye).

```
  Wayland istemcileri      Xwayland (talep üzerine)      Ekran paylaşımı portalı (talep üzerine)
        | Wayland soketi          |                               | D-Bus
  +-----v-------------------------v-------------------------------v---------------------+
  | ddesktop süreci · tek thread · tek poll()                                            |
  |  +---------------------------------+          +----------------------------------+   |
  |  | C zarı: konuşur                 | olaylar  | Goose çekirdeği: düşünür         |   |
  |  | libwayland-server               | 32 B --> | sahne: Win[..256], Anim[..32]    |   |
  |  | wlroots: backend, allocator,    |          | pencere yöneticisi, odak, kısayol|   |
  |  |   protokoller                   | <-- 64 B | shell: bar, launcher, ayar, kilit|   |
  |  | renderer: GLES2 ya da Vulkan,   | çizim    | animasyon, hasar, tema           |   |
  |  |   6 shader                      | listesi  | bildirimler, aktivite monitörü   |   |
  |  | libinput · xkbcommon · libseat  |          |                                  |   |
  |  | FreeType · libdbus · libpng     |          | heap yok; her kare tek store ile |   |
  |  | bütün callback'ler burada kalır |          | silinir                          |   |
  |  +----------------+----------------+          +----------------------------------+   |
  +-------------------|-----------------------------------------------------------------+
                      | ioctl, evdev, dmabuf
  +-------------------v-----------------------------------------------------------------+
  | Linux: DRM/KMS, GBM, evdev, sistem D-Bus                                            |
  +-------------------------------------------------------------------------------------+
```

C zarı yalnızca konuşur: protokolleri, aygıtları ve GPU'yu yönetir, karar vermez. Goose çekirdeği yalnızca düşünür: hangi pencere nerede, ne odakta, ne çizilecek. Xwayland ve portal ayrı süreçlerdir ve yalnızca ihtiyaç olduğunda başlar.

### wlroots: çerçeve değil, parça kutusu

wlroots'u kullanıyoruz ama yalnızca zor ve sıkıcı parçaları için: DRM/KMS backend, GBM allocator, libseat oturumu, `xdg-shell`, `linux-dmabuf`, `wl_seat`, `wl_data_device`, `viewporter`, `fractional-scale`, `presentation-time`, `cursor-shape`, `tearing-control`, `pointer-constraints`, `relative-pointer`. Statik derlenir, yalnızca `drm` ve `libinput` backend'leri açık (geliştirme derlemesinde iç içe çalışmak için `wayland` ve test için `headless` backend'i de açılabilir).

Kullanmadığımız: `wlr_scene` (sahne Goose'ta), `layer-shell` (shell içeride), XCursor yöneticisi. Faz 0 ölçümü wlroots'un kendisinin pahalı olduğunu gösterirse, önce yalnızca o parça değişir; her şeyi sıfırdan yazmak hedef değil.

## Goose veri modeli, olay halkası, komutlar

Bütün masaüstü durumu birkaç sabit kapasiteli dizidir; 256 pencerenin tamamı 32 KiB tutar. Sözdizimi Goose README örneklerine göre yazılmış bir taslaktır, derleyiciyle doğrulanacak.

### Sahne

```
struct Rect  { x: i32, y: i32, w: i32, h: i32 }
struct Xform { dx: f32, dy: f32, s: f32, a: f32 }      // kaydırma, ölçek, opaklık

struct Win {
    id: u32,          // zardaki yüzey tablosuna sabit tutamaç
    box: Rect,        // mantıksal koordinat
    ws: u8,           // çalışma alanı
    flags: u16,       // MAPPED FOCUSED FULLSCREEN MAXIMIZED URGENT SSD
    tex: u32,         // zardaki güncel doku yuvası
    anim: u16,        // anims içinde indeks, 0xFFFF = yok
    title_len: u8,
    title: u8[96]     // yalnızca çizilecek kadarı kopyalanır
}                     // ~128 bayt

struct Anim { win: u32, t0: u32, dur: u16, curve: u8, from: Xform, to: Xform }   // 48 bayt
```

### Ömürler

Goose'un veri yığınları masaüstünün doğal ömürleriyle birebir örtüşüyor. Kare başına üretilen her şey `draw()` kapsamında yaşar ve fonksiyon dönünce tek bir store ile silinir: her kare bedava bir arena.

| Ömür | Ne | Goose'ta nerede |
| --- | --- | --- |
| Kare | Çizim listesi, hasar bölgeleri, metin yerleşimi | `draw()` kapsamı; dönüşte serbest |
| Oturum | Pencereler, çıktılar, ayarlar, tema | Sabit kapasiteli global diziler (`Win[..256]`) |
| Geçici arayüz | Launcher girdileri, ayarlar sayfası, süreç tablosu | `slice_pool`; panel kapanınca boşaltılır |
| Kalıcı | Pencere yerleşimi, son kullanılanlar | `to_bytes()` ile dosyaya; `from_bytes()` açarken doğrular |

Ayarlar düz metin kalır (`~/.config/ddesktop/rc`, `anahtar = değer`): insan düzenler, ayarlar penceresi aynı dosyayı yazar. XML yok, yeniden yükleme IPC'si yok; değişiklik aynı süreçte anında uygulanır.

### Olay halkası (C → Goose)

C tarafı bütün wlroots ve libwayland listener'larını kendisi tutar. Her listener tek iş yapar: 32 baytlık bir kaydı halkaya ekler. Dizeler (başlık, app_id) halkaya girmez; Goose ihtiyaç duyarsa ister.

```c
typedef struct {
    uint16_t kind;      /* MAP UNMAP COMMIT TITLE KEY BUTTON MOTION AXIS OUTPUT VBLANK DBUS ... */
    uint16_t sub;
    uint32_t id;        /* yüzey, çıktı ya da aygıt tutamacı */
    int32_t  a, b, c, d;
    uint32_t time_ms;
    uint32_t pad;
} dd_ev;               /* 32 bayt; 1024 kayıtlık halka = 32 KiB */
```

### Komutlar (Goose → C)

```
extern fn dd_wait(timeout_ms: i32) -> i32;            // tek poll(): wayland, libinput, drm, dbus, timerfd
extern fn dd_drain(out: Ev[:]) -> i32;                // halkadan en çok out.len kayıt kopyala
extern fn dd_title(id: u32, out: u8[:]) -> i32;
extern fn dd_configure(id: u32, w: i32, h: i32) -> i32;
extern fn dd_focus(id: u32) -> i32;
extern fn dd_close(id: u32) -> i32;
extern fn dd_frame(out: u32, cmds: Cmd[:], damage: Rect[:]) -> i32;
extern fn dd_spawn(cmd: u8[:]) -> i32;
```

### Ana döngü

```
fn run() {
    while true {
        dd_wait(next_deadline_ms());      // animasyon yoksa -1: sonsuza kadar uyu
        drain_and_handle();               // olaylar → sahne durumu
        draw_damaged_outputs();           // hasarlı çıktı yoksa hiçbir şey çizme
    }
}
```

Karar mantığının tamamı (odak, yığın sırası, yerleşim, kısayollar, animasyon) Goose'ta, test edilebilir saf fonksiyonlardır. Testler sahte bir `Ev` dizisi besler, çıkan `Cmd` listesini karşılaştırır; GPU ya da Wayland gerekmez.

## Render: tek sahne, çizim listesi, sıfır ara buffer

Goose her hasarlı karede en çok 1024 komutluk bir çizim listesi üretir (komut başına 64 bayt, toplam 64 KiB, kare bitince silinir). C tarafı listeyi altı shader ile yürütür. Shell öğelerinin hiçbiri kendi buffer'ına sahip değil; bar, menü, başlık çubuğu, bildirim aynı render geçişinde çizilir.

| Shader | Çizdiği | Bellek |
| --- | --- | --- |
| `quad` | İstemci dokusu; köşe SDF kırpması, opaklık, dönüşüm | İstemcinin dokusu, kopya yok |
| `rect` | Dolgu ve kenarlıklı dikdörtgen (SDF) | 0 |
| `shadow` | Gölge, analitik (tema kenar çizgisi kullanıyorsa kapalı) | 0 |
| `glyph` | Metin, A8 atlastan | 512×512 A8 atlas = 256 KiB GPU |
| `blur` | İki yönlü Kawase, çeyrek çözünürlük | 1440p'de 2 × 640×360 RGBA = 1,76 MiB GPU |
| `sounding` | Prosedürel varsayılan duvar kâğıdı (izobat çizgileri) | 0 doku |

### Kurallar

- **Hesaplanabileni saklama.** Gölge, köşe, kenarlık, buton, imleç, duvar kâğıdı formül.
- **Referans verilebileni kopyalama.** İstemci dmabuf'ları doğrudan doku olarak içe alınır. shm istemcilerinin buffer'ı yüklenir yüklenmez `wl_buffer.release` gönderilir; istemci üçlü yerine ikili buffer ile yaşayabilir.
- **Birlikte olanları ayırma.** Bar, launcher, ayarlar, kilit ekranı Wayland istemcisi değil, sahne öğesi. Kilit ekranını compositor kendisi çizdiği için kilitle açılma arasında yarış durumu yok.
- **Hiçbir şey kıpırdamıyorsa uyanma.** Hasar yoksa kare yok; animasyon yoksa zamanlayıcı yok; saat dakika sınırında bir kez uyanır.

### Blur

Üç mod var, varsayılan ikincisi:

1. `off`: blur yok.
2. `wallpaper`: panellerin arkası yalnızca duvar kâğıdının bulanık hali. Duvar kâğıdı değişince bir kez hesaplanır, kare maliyeti sıfır.
3. `live`: panelin arkasındaki pencereler de bulanıklaşır; yalnızca panelin altında hasar varsa yeniden hesaplanır.

### Animasyon

Bir animasyon bir `Anim` kaydıdır (48 bayt): başlangıç zamanı, süre, eğri, iki `Xform`. Renderer her karede `t = (now - t0) / dur` hesaplar ve mevcut istemci dokusunu dönüştürür. Kare kaydı yok, ayrı thread yok. Kapanış animasyonu son dokuyu animasyon süresince tutar (120 ms) ve hemen bırakır.

| Olay | Süre | Dönüşüm | Eğri |
| --- | --- | --- | --- |
| Pencere açılışı | 160 ms | ölçek 0,97 → 1, opaklık 0 → 1, y +6 px → 0 | `cubic-bezier(.22,.8,.3,1)` |
| Pencere kapanışı | 120 ms | ölçek 1 → 0,98, opaklık 1 → 0 | `cubic-bezier(.5,0,.75,.2)` |
| Maximize | 180 ms | geometri bir kez değişir, dönüşüm canlanır | ease-out |
| Çalışma alanı değişimi | 220 ms | yatay kaydırma, ekran genişliği | kritik sönümlü yay, ω = 26 |
| Kenara yapışma | 180 ms | kutu → hedef kutu | kritik sönümlü yay |

Kritik sönümlü yay kapalı formdadır; durum tutmaz, her karede yeniden hesaplanır: `x(t) = 1 − (1 + ωt)·e^(−ωt)`.

### Duvar kâğıdı, ikonlar, imleç

- **Duvar kâğıdı şeritlerle yüklenir.** JPEG/PNG 64 satırlık şeritler halinde çözülüp GPU dokusuna `glTexSubImage2D` ile yazılır. 2560 genişlikte CPU tepe noktası bir şerit: 640 KiB. Tam görüntü (14 MiB) CPU'da hiç bulunmaz.
- **İkonlar tek atlasta.** 512×512 RGBA = 1 MiB GPU, 48 px'lik 100 ikon sığar. Tema PNG'leri tercih edilir; yalnızca SVG'si olan uygulama için tek dosyalık küçük bir rasterleştirici (ör. nanosvg), librsvg değil. Launcher kapanınca atlas satırları serbest.
- **İmleç yerleşik.** Sekiz şekil (ok, metin, el, bekle, dört boyutlandırma) bir kez donanım imleç düzlemine çizilir: 64×64×4 = 16 KiB.

### Doğrudan scanout ve oyunlar

Tek bir opak istemci bir çıktıyı tam kaplıyorsa ve buffer'ı scanout'a uygunsa, kompozisyon atlanır ve buffer doğrudan ekrana verilir. Bu karar Goose'ta tek satır: `out.mode = SCANOUT(win)`; C tarafı `wlr_output_test` ile dener, olmazsa normal yola döner. `tearing-control`, `pointer-constraints` ve `relative-pointer` oyunlar için 0.1.0'dan önce gelir.

## Bellek bütçesi ve ölçüm protokolü

Hedef üç sayıyla tanımlanır ve üçü de her sürümde yayınlanır: **Private Dirty ≤ 6 MiB** (gerçekten bizim suçumuz olan bellek), **PSS ≤ 10 MiB** (adil pay), **RSS ≤ 16 MiB** (manşet). 16 MiB PSS tutturulursa öyle yazılır; asla RSS diye sunulmaz.

Boşta PSS hedefi, 1 çıktı, 0 istemci (önerilen hedefler, ölçülmedi):

| Kalem | PSS hedefi |
| --- | --- |
| GPU sürücüsü + renderer (en büyük belirsizlik) | 4,0 MiB |
| wlroots backend, libinput, xkbcommon | 2,0 MiB |
| Metin: FreeType, 2 yüz, atlas | 1,0 MiB |
| Pay | 1,0 MiB |
| Goose çekirdeği (sahne, WM, shell) | 0,5 MiB |
| Wayland sunucusu + protokoller | 0,5 MiB |
| D-Bus + sistem entegrasyonu | 0,5 MiB |
| libc, yükleyici, binary | 0,5 MiB |
| **Toplam** | **10,0 MiB** |

### Raporun satırları

Her ölçüm aynı tabloyu üretir. İstemci buffer'ları ve yardımcı süreçler ayrı satır; tüm oturum toplamı en altta.

| Satır | Kaynak |
| --- | --- |
| RssAnon, RssFile, RssShmem | `/proc/PID/status` |
| PSS, Private Dirty | `/proc/PID/smaps_rollup` |
| GPU bellek (sürücü destekliyorsa) | `/proc/PID/fdinfo/*` içindeki `drm-` satırları |
| Boşta uyanma/sn | `perf stat -e 'sched:sched_wakeup'` 60 sn |
| Kare süresi p50/p99 | `presentation-time` geri bildirimi |
| Xwayland, portal | Ayrı satırlar, aynı metrikler |

### Faz 0: önce labwc'yi ve zeminleri ölç

```sh
pid=$(pgrep -x labwc | head -n1)
grep -E 'VmRSS|RssAnon|RssFile|RssShmem' /proc/$pid/status
cat /proc/$pid/smaps_rollup
pmap -x "$pid" | sort -k3 -nr | head -30
ldd "$(command -v labwc)" | wc -l
grep -H '^drm-' /proc/$pid/fdinfo/* 2>/dev/null
```

Sonra aynı senaryoda (1 çıktı, 0 istemci, 60 sn boşta) beş deney:

| Deney | Neyi ayırır |
| --- | --- |
| A: boş Goose binary'si | Dil ve libc tabanı |
| B: Goose + libwayland-server, ekransız | Protokol maliyeti |
| C: tinywl, statik wlroots, `WLR_RENDERER=pixman` | Renderer'sız çerçeve maliyeti |
| D: aynı tinywl, `gles2` | GL sürücüsü maliyeti (C ile farkı) |
| E: aynı tinywl, `vulkan` | Vulkan sürücüsü maliyeti (C ile farkı) |

D ile E arasındaki fark renderer kararını verir. C tek başına 6 MiB PSS'i aşarsa wlroots'un hangi parçasının pahalı olduğu `heaptrack` ile bulunur ve yalnızca o parça değişir.

### Kapı

`tools/measure.sh` her sürümde çalışır ve sonucu `MEASURED.md`'ye ekler. Bir değişiklik PSS'i 256 KiB'tan fazla artırıyorsa commit mesajı nedenini söylemek zorunda; bütçe çizgisini aşan sürüm yayınlanmaz.

## Masaüstü arayüz tasarımı

Görsel dil bir deniz haritasından geliyor: beyaz derin su, açık mavi sığ su, siyah iskandil rakamları ve dikkat edilmesi gereken her şey için tek bir macenta. Bellek derinlik gibi ölçülür, ddesktop sığ suda durur. Ayrıntılı token'lar, tipografi ve hareket kuralları için `DESIGN.md` tek doğruluk kaynağıdır.

### Tema: Chart

| Rol | Gündüz | Gece |
| --- | --- | --- |
| Zemin (derin su) | `oklch(.985 .004 230)` | `oklch(.165 .02 240)` |
| Yüzey (pencere, panel) | `oklch(.998 .002 230)` | `oklch(.205 .022 240)` |
| Mürekkep | `oklch(.24 .025 245)` | `oklch(.91 .012 235)` |
| İkincil metin | `oklch(.47 .025 240)` | `oklch(.71 .02 235)` |
| Kenar | `oklch(.83 .02 235)` | `oklch(.34 .025 240)` |
| Sığ su | `oklch(.895 .04 230)` | `oklch(.255 .04 235)` |
| Orta su | `oklch(.945 .022 230)` | `oklch(.205 .03 235)` |
| İzobat çizgisi | `oklch(.72 .06 232)` | `oklch(.42 .05 235)` |
| Kara | `oklch(.915 .075 95)` | `oklch(.29 .035 95)` |
| Macenta (yalnızca uyarı) | `oklch(.52 .19 355)` | `oklch(.74 .13 355)` |

Dağılım 60/30/10: beyaz ve mürekkep, su tonları, macenta. Macenta odak ya da seçim rengi değil; yalnızca dikkat isteyen şeyler için (sürücü bütçesi, kapılar, kapatma butonu üzerine gelince). Seçili durum mürekkep dolgu, odak mavi halka. Yükselti gölgeyle değil kenarla gösterilir; köşe yarıçapı tek değer, 3 px. Arayüz yazısı IBM Plex Sans 13 px, rakamlar IBM Plex Mono tabular. Font yolları sabit, Fontconfig yok.

### Parçalar

- **Bar.** Üstte 30 px, tam genişlik, arkası duvar kâğıdı blur'ü. Solda `dd` işareti (launcher), sonra çalışma alanları dört kısa iskandil çizgisi olarak: dolu mürekkep çizgi etkin alan, içi boş çizgi pencere var, noktalı çizgi boş. Ortada odaktaki pencerenin başlığı. Sağda tepsi, ağ, ses, pil ve saat; saat mono.
- **Pencere.** 3 px köşe yarıçapı, 32 px sunucu tarafı başlık çubuğu, başlık solda. Sağda üç çizgi butonu (–, □, ×), her biri 28 px hedef. Pencere bir harita ek paftası gibi: 1 px kenar, gölge yok. Odakta kenar 2 px mürekkebe döner ve başlık çubuğu orta su tonunu alır; trafik ışığı yok.
- **Launcher.** `Super` ile ekran ortasında tek sütun: görünür etiket, arama alanı ve 8 sonuç, her biri 24 px ikon + ad + kategori. Yazdıkça süzülür; ok tuşları, Enter, Esc; boş durum metni var. Izgara yok.
- **Pencere geçişi (`Alt+Tab`).** Ortada yatay şerit: ikon, başlık ve canlı küçük resim. Küçük resim yeni bir buffer değil; istemcinin mevcut dokusu küçültülerek çizilir.
- **Ayarlar ve Aktivite Monitörü.** Aynı süreçte çizilen yerleşik pencereler; davranışları istemci pencereleriyle aynı. Kapandıklarında havuzları boşalır; süreç tablosu yalnızca monitör açıkken okunur.
- **Bildirimler.** `org.freedesktop.Notifications` süreç içinde. Sağ üstte en çok üç kart, 6 sn, üzerine gelince durur.
- **Kısa göstergeler.** Ses ve parlaklık için ekran altında ince bir iskandil cetveli, 1,2 sn.
- **Kilit ekranı.** Saat, tarih, parola alanı; arkada duvar kâğıdı blur'ü. Kilitliyken sahne hiçbir istemci dokusu çizmez.

### Varsayılan duvar kâğıdı: Sounding

Gürültü alanından türetilen derinlik bölgeleri düz tonlarla, aralarındaki izobatlar ince çizgilerle; kara sarımsı, kıyı çizgisi koyu. Suda tek tek iskandil rakamları. Küçük bir fragment shader, sıfır doku. Referans uygulama `site/index.html` içindeki WebGL shader'ı (`FS` sabiti) ve onun JS ikizi `depthAt`. Duvar kâğıdı değişmediği için bir kez çizilir; "Gelgit" ayarı açılırsa yavaşça kayar ve her vblank'te kare çizer (ayarda maliyeti yazılı).

## Yol haritası

Önce ölçüm fazı geliyor; bazı sürümlerin bir kapısı var. Kapısını geçemeyen sürüm yayınlanmaz.

| Sürüm | Hedef | İçerik | Kapı |
| --- | --- | --- | --- |
| Faz 0 | Ölç | labwc'yi üç metrikle ölç, beş deneyi çalıştır | Renderer seçildi |
| 0.0.1 | Bir terminal | Tek çıktı, xdg-shell, klavye ve fare, olay halkası | PSS ≤ 6 MiB |
| 0.0.2 | Pencere yöneticisi | Odak, taşı ve boyutlandır, Alt+Tab, çalışma alanları | |
| 0.0.3 | Shell içeri taşınır | bar kodu sahneye, Sounding duvar kâğıdı, launcher | PSS ≤ 8 MiB |
| 0.0.4 | Görünüş | Animasyon, blur, başlık çubuğu | |
| 0.0.5 | Sistem | Ayarlar, tepsi, bildirimler, kilit, aktivite monitörü | PSS ≤ 10, RSS ≤ 16 |
| 0.0.6 | Çoklu ekran | Ölçekleme, doğrudan scanout, adaptive sync | |
| 0.1.0 | Günlük kullanım | Xwayland, oyun protokolleri, ekran paylaşımı | 30 gün çökmeden |

bar'ın `mode_bar.goose`, `mode_settings.goose`, `mode_monitor.goose` ve `theme.goose` dosyaları 0.0.3 ile 0.0.5 arasında sahneye taşınır; `wl_bridge.c` içindeki istemci kodu ise zarın sunucu tarafıyla değişir.

## Riskler, açık sorular, isim

| Risk | Etkisi | Yanıt |
| --- | --- | --- |
| Tek süreç çökerse bütün istemciler ölür | En pahalı hata türü | Goose bellek güvenli, çökme yüzeyi C zarı; zar küçük tutulur ve sahte olaylarla fuzz edilir. Goose kontrolü başarısız olursa yerleşim `to_bytes()` ile diske yazılır, yeniden başlayınca açılan uygulamalar eski yerine oturur |
| Sürücü tek başına bütçeyi yer | 16 MiB hedefi tutmaz | Faz 0 kapısı: ölçüm kötüyse Vulkan yolu ya da hedefin GPU'ya göre ayrı yayınlanması |
| NVIDIA özel sürücüsü | Hedef ulaşılamaz olabilir | Ayrı sütunda raporlanır, gizlenmez |
| Goose'un olgunluğu | Derleyici hatası, sözdizimi değişimi | Zar ile çekirdek arası sözleşme düz C struct'ları; gerekirse çekirdek başka dile taşınabilir |
| Protokol eksikliği | Bazı uygulamalar çalışmaz | wlroots'un hazır protokol uygulamaları kullanılır; liste uygulamaların ihtiyacına göre, shell'lerin değil |
| Ekran paylaşımı | Discord/Meet için portal gerekir | `xdg-desktop-portal-wlr` dış süreç, D-Bus ile talep üzerine; ölçümde ayrı satır |

### Açık sorular

- [ ] Ana makinedeki GPU hangisi? Bütçenin en büyük kalemi buna bağlı.
- [ ] `layer-shell` dış araçlar (fuzzel, mako, swaylock) için desteklensin mi, yoksa 0.1.0 sonrasına mı kalsın?
- [ ] Betik/IPC gerekecek mi? Gerekirse Unix soketinde satır tabanlı bir protokol, ~200 satır.
- [ ] bar ayrı bir proje olarak yaşamaya devam edecek mi, yoksa ddesktop'un bir modu mu olacak?

### İsim

**ddesktop**, okunuşu "di desktop": the desktop. İki d, ddawnlll'ın da baş harfi. Ad küçük harfle yazılır.

Tek dikkat: çalıştırılabilir dosyanın adı `dd` olamaz; coreutils'in `dd`'si 1974'ten beri orada. Binary `ddesktop`, ayarlar `~/.config/ddesktop/`, oturum dosyası `ddesktop.desktop`.
