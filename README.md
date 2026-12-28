# Voiceset

Chrome’da her sekmenin sesini Mac’in menü çubuğundan ayrı ayrı ayarla. Panel son kullandığın üç web sekmesiyle açılır. **Tümünü gör** listeyi genişletir, büyüteç tüm sekmelerde arar.

<img src="docs/preview.png" width="490" alt="YouTube, Spotify ve Meet için üç ayrı ses sürgüsü ve altta Tümünü gör düğmesi">

*Örnek görünüm. Görsel, uygulamanın kendi arayüzünde temsili sekmelerle oluşturuldu.*

## İki kullanım örneği

- **Ders izlerken müziği kıs.** YouTube sürgüsünü %75’e, Spotify’ı %20’ye getir. Kesin bir değer için site adına tıkla, sayıyı yaz ve Enter’a bas. Açık sekmen değişmez.
- **Toplantıya odaklan.** Meet satırının sesi açıksa sağ tıkla ve **Yalnız dinle** seç. Görüşme bitince aynı menüden **Diğer sesleri geri aç** seçeneğine bas. Önceden susturduğun sekmeler sessiz kalır.

## Kurulum

Apple işlemcili bir Mac, macOS 26 veya üstü, macOS 26 SDK’sını içeren Xcode ve Chrome 116 veya üstü gerekir. Terminal’de şu komutları çalıştır.

```sh
git clone https://github.com/KadirHarmanc/Voiceset.git
cd Voiceset
./build.sh
open build/SekmeSesleri.app
```

1. Chrome’da `chrome://extensions` sayfasını açıp **Geliştirici modu** seçeneğini etkinleştir.
2. **Paketlenmemiş öğe yükle** düğmesine bas ve `build/SekmeSesleri/` klasörünü seç.
3. Mac’in menü çubuğundaki sürgü simgesine tıkla. Chrome’da **⌥ ⇧ V** kısayolu da paneli açar.

Uygulama ile yardımcı klasörünü yan yana tut. Uygulama yerel mesajlaşma iznini bu klasörün konumuna göre ayarlar. İkisini taşırsan uygulamayı yeni yerinden başlat ve Chrome yardımcısını yeni konumundan yükle. Yerel derleme Apple tarafından noter onayı almamıştır.

## Kontroller

| İşlem | Nasıl yapılır? |
| --- | --- |
| Paneli aç veya gizle | Menü çubuğundaki sürgü simgesine tıkla. Chrome’da başka bir sekmeye geçince panel otomatik gizlenir ve ses ayarların korunur. |
| Tek sekmeyi sustur veya geri aç | Satırın sağındaki hoparlöre ya da hareketli ses dalgasına tıkla. |
| Bir sekmeyi listenin başında tut | Satıra sağ tıkla ve **Üste sabitle** seç. |
| Aynı sitedeki iki sekmeyi ayırt et | Numaralı site adının üzerinde bekle. Açılan ipucunda tam başlığı görürsün. |
| Mac’in çıkış sesini de göster | **… → Panel → Mac sesini göster** seçeneğini aç. |

%100, oynatıcının kendi ses düzeyidir. Bazı özel oynatıcılar normal ayara yanıt vermeyebilir. O sekmedeyken **⌥ ⇧ A** ile ses çıkışını doğrudan bağlayabilirsin. Chrome paylaşım göstergesi gösterebilir ve seste hafif bir gecikme olabilir. Bağlantıyı kesmek için satıra sağ tıkla ve **Ses bağlantısını kes** seç.

Gizli pencereler, Chrome’un özel sayfaları, Chrome Web Mağazası ve korumalı içerikler desteklenmez.

## Gizlilik ve izinler

Chrome yardımcısı, HTTP ve HTTPS sayfalarındaki oynatıcıları ayarlamak için site erişimi ister. Sekme başlıkları, site kökenleri, simgeler ve ses durumu yerel mesajlaşmayla Mac uygulamasına aktarılır. Doğrudan ses bağlantısı yalnızca seçilen sekmenin sesini Chrome içinde işler. Uygulama ses kaydetmez ve mikrofon erişimi istemez.

## Güncelleme ve kaldırma

- **Güncellemek için** uygulamadan çık, proje klasöründe `git pull --ff-only` ve `./build.sh` komutlarını çalıştır. Uygulamayı açıp Chrome’daki yardımcıyı yeniden yükle. Yardımcıyı yeniden yüklemek geçerli oturumdaki ayarları sıfırlayabilir.
- **Kaldırmak için** önce **… → Panel → Tüm sekmeleri sıfırla** seçeneğini kullan. Uygulamadan çık, Chrome yardımcısını kaldır ve uygulamayı sil. Yerel mesajlaşma kaydını da silebilirsin. Dosya yolu `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/local.sekmesesleri.desktop.json` şeklindedir.

## Testler

Node.js 22 veya üstü kuruluysa proje klasöründe `./test.sh` çalıştır. Swift testleri paneli ve sekme durumunu, JavaScript testleri Chrome API’lerini taklit ederek ses denetimini ve sekme geçişlerini kontrol eder. Derleme çıktıları `build/` altında kalır.
