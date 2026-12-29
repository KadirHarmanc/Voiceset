# Voiceset

Mac uygulamalarının ve Chrome sekmelerinin sesini menü çubuğundan ayrı ayrı ayarla. Küçük panelde üç satır görünür. **Tümünü gör** listeyi genişletir. Büyüteç hem uygulamalarda hem sekmelerde arar.

<img src="docs/preview.png" width="490" alt="YouTube, Spotify ve Meet için üç ayrı ses sürgüsü ve altta Tümünü gör düğmesi">

*Örnek görünüm. Görsel, uygulamanın kendi arayüzünde temsili sekmelerle oluşturuldu.*

## İki kullanım örneği

- **Ders izlerken müziği kıs.** YouTube sürgüsünü %75’e, Spotify’ı %20’ye getir. Kesin bir değer için site adına tıkla, sayıyı yaz ve Enter’a bas. Açık sekmen değişmez.
- **Toplantıya odaklan.** Meet satırının sesi açıksa sağ tıkla ve **Yalnız dinle** seç. Görüşme bitince aynı menüden **Diğer sesleri geri aç** seçeneğine bas. Önceden susturduğun sekmeler sessiz kalır.

## Google Meet

Sürgüyü kıstığın hâlde konuşmalar aynı yükseklikte geliyorsa Meet sekmesinin ses çıkışını doğrudan bağla.

1. Chrome’da görüşmenin açık olduğu sekmeye geç ve **⌥ ⇧ A** (Option + Shift + A) tuşlarına bas.
2. Açılan panelde **Meet** sürgüsünü ayarla. Daha önce seçtiğin yüzde bağlantı başlarken uygulanır. Diğer sekmelerin sesi ve mikrofonun değişmez.
3. Bağlantıyı kontrol etmek için Meet satırına sağ tıkla. **Ses bağlantısını kes** seçeneği görünüyorsa bağlantı etkin. Bu seçeneğe basarsan bağlantı kesilir ve o sekmenin ses ayarı sıfırlanır.

Chrome bir paylaşım simgesi gösterebilir. Voiceset yalnızca o sekmenin sesini yerel olarak işler. Chrome’u yeniden başlattığında veya görüşmeyi yeni bir sekmede açtığında **⌥ ⇧ A** tuşlarına tekrar bas.

Kısayol çalışmıyorsa `chrome://extensions/shortcuts` sayfasında **Sekme sesleri** altında **Aktif sekmenin ses çıkışını doğrudan mikserden geçir** komutunu kontrol et. **⌥ ⇧ V** yalnızca paneli açar.

## Yapay zekâ ile kurulum

Mac’inde uygulama kurabilen bir asistana aşağıdaki metni kopyalayabilirsin.

```text
https://github.com/KadirHarmanc/Voiceset deposundaki README’yi izleyerek
Mac uygulamasını ve Chrome yardımcısını kur. Kuruluysa mevcut kopyayı kullan.

Bana “Mac’te oturum açtığında Voiceset otomatik başlasın mı?” diye sor.
Yalnızca evet dersem SekmeSesleri.app’i oturum açma öğelerine ekle.
Zaten listedeyse ikinci kez ekleme. Onay vermezsem mevcut ayarı koru.

Otomatik başlatmayı seçersem uygulamanın listede olduğunu doğrula.
Açılışta yalnızca menü çubuğu simgesi görünsün. Simgeye tıklayınca panelin
açıldığını, dışarı tıklayınca kapandığını kontrol et.
```

Voiceset zaten kuruluysa ve yalnızca otomatik başlatmayı açmak istiyorsan şu kısa istek yeterli.

```text
Mac’te oturum açtığımda Voiceset otomatik başlasın. Kurulu SekmeSesleri.app’i
oturum açma öğelerine bir kez ekle ve kaydı doğrula. Panel kapalı kalsın,
sağ üstte yalnızca menü çubuğu simgesi görünsün.
```

## Kurulum

Apple işlemcili bir Mac, macOS 26 veya üstü, macOS 26 veya üstü bir SDK içeren Xcode gerekir. Chrome sekmeleri için Chrome 116 veya üstünü kullan. Mac uygulamalarını tek başına denetlemek için Chrome’u açman gerekmez. Terminal’de şu komutları çalıştır.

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

## Mac ile birlikte başlatma

**Otomatik başlatma isteğe bağlıdır.** Normal kurulum oturum açma öğelerini değiştirmez. Uygulama başladığında menü çubuğunda yalnızca sürgü simgesi görünür. Paneli simgeye tıklayarak veya Chrome’da **⌥ ⇧ V** ile açabilirsin.

Otomatik başlatmak için **Sistem Ayarları → Genel → Oturum Açma Öğeleri ve Genişletmeler** bölümünde **Oturum Açıldığında Aç** listesindeki **+** düğmesiyle kurulu `SekmeSesleri.app` dosyasını ekle. Kaynaktan derlediysen dosya `build/SekmeSesleri.app` konumundadır. Otomatik başlatmayı kapatmak için aynı listeden uygulamayı seçip **−** düğmesine bas.

## Mac uygulamaları

Panel açıkken ses çıkışı kullanan Mac uygulamalarını tarar. Spotify, Müzik, TV, QuickTime Player ve VLC açık oldukları sürece duraklatıldıklarında da görünür. Chrome yardımcısı sekmeleri getirdiğinde aynı ses için ikinci bir Chrome satırı gösterilmez. Tarayıcıdaki Spotify ile Mac uygulaması ayrı satırlardır.

- **İlk bağlantı** için uygulama satırında **Bağla** seçeneğine bas. Listeyi açmak tek başına izin istemez. macOS izin penceresine geçince panel kapanırsa menü çubuğundan yeniden aç.
- **Oynatıcılar** için macOS’un Otomasyon izniyle uygulamanın kendi ses ayarı kullanılır. QuickTime’da öndeki film denetlenir. Gerekirse **Sistem Ayarları → Gizlilik ve Güvenlik → Otomasyon** bölümünü kontrol et.
- **Diğer uygulamalar** ses çalarken bağlanabilir. macOS sistem sesine erişim isteyebilir. Yalnızca seçilen uygulamanın çıkışı o anki stereo aygıtta işlenir. Ses diske kaydedilmez, mikrofona erişilmez. Sanal aygıtlar, çok kanallı veya farklı çıkışa yönlendirilmiş akışlar desteklenmez.
- **Ses ayarı** için sürgüyü kullan veya isme tıklayıp yüzde gir. Sağdaki simgeyle sesi kapatıp açabilirsin. Sekmeleri topluca susturmak Mac uygulamalarını etkilemez.
- **Doğrudan bağlantı** panel gizlense de kısık veya sessiz düzeyde sürer. Sağ tıkla ve **Ses bağlantısını kes** seç. %100’de paneli kapatmak, oynatıcı sürecinin durması veya çıkış aygıtının değişmesi de bu bağlantıyı sonlandırabilir. Yeniden bağlamak için **Bağla** seçeneğini kullan. Bu geçici ayar Mac yeniden başlatıldığında otomatik uygulanmaz.

## Kontroller

| İşlem | Nasıl yapılır? |
| --- | --- |
| Paneli aç veya gizle | Menü çubuğundaki sürgü simgesine bir kez tıkla, panel açılır. Aynı simgeye tekrar tıkla, panel kapanır. Panelin dışına tıklayınca veya Chrome’da sekme değiştirince panel kapanır. Ses ayarların korunur. |
| Tek sekmeyi sustur veya geri aç | Satırın sağındaki hoparlöre ya da hareketli ses dalgasına tıkla. |
| Bir sekmeyi listenin başında tut | Satıra sağ tıkla ve **Üste sabitle** seç. |
| Aynı sitedeki iki sekmeyi ayırt et | Numaralı site adının üzerinde bekle. Açılan ipucunda tam başlığı görürsün. |
| Mac’in çıkış sesini de göster | **… → Panel → Mac sesini göster** seçeneğini aç. |

%100, oynatıcının kendi ses düzeyidir. Bazı özel oynatıcılar normal ayara yanıt vermeyebilir. O sekmedeyken **⌥ ⇧ A** ile ses çıkışını doğrudan bağlayabilirsin. Chrome paylaşım göstergesi gösterebilir ve seste hafif bir gecikme olabilir. Bağlantıyı kesmek için satıra sağ tıkla ve **Ses bağlantısını kes** seç.

Gizli pencereler, Chrome’un özel sayfaları, Chrome Web Mağazası ve korumalı içerikler desteklenmez.

## Yeniden başlatınca

Chrome aynı sayfayı tekrar açınca son ses düzeyini ve o sekme için seçtiğin sessiz modunu geri yükler. Bunun için Mac panelinin açık olması gerekmez. Uyuyan sekmeler yüklenene kadar bekler. Aynı adres birden çok sekmede açıksa eşleşme sekme sırasına göre yapılır. Adres değişirse ayrı bir ayar kullanılır.

**Yalnız dinle** ve toplu susturma geçicidir. Doğrudan ses bağlantısını yeniden başlatmak için **⌥ ⇧ A** kullan. Önceki stereo dengesi bağlanınca uygulanır.

Tek bir ayarı silmek için satıra sağ tıklayıp **Sıfırla** seç. **… → Panel → Tüm sekmeleri sıfırla** kapalı sayfaların kayıtlarını da siler.

## Gizlilik ve izinler

Chrome yardımcısı, HTTP ve HTTPS sayfalarındaki oynatıcıları ayarlamak için site erişimi ister. Sekme başlıkları, site kökenleri, simgeler ve ses durumu yerel mesajlaşmayla Mac uygulamasına aktarılır. Doğrudan ses bağlantısı yalnızca seçilen sekmenin sesini Chrome içinde işler. Uygulama ses kaydetmez ve mikrofon erişimi istemez.

Sekme ayarları Chrome profilinde yerel olarak tutulur. En son ayarlanan 512 sayfa için adresin SHA-256 özeti, aynı adresin kopyaları arasındaki sıra ve ses tercihleri saklanır. Kayda açık adres ve sekme başlığı yazılmaz. Panel, açıkken dışarı tıklamayı algılar. Tıklamaları kaydetmez.

## Güncelleme ve kaldırma

- **Güncellemek için** uygulamadan çık, proje klasöründe `git pull --ff-only` ve `./build.sh` komutlarını çalıştır. Önce yeni uygulamayı aç. Sekmeler göründükten sonra Chrome’u tamamen kapatıp aç. 2.6 öncesi sürümden geçerken yalnızca site ve başlık özeti tek bir sekmeyle eşleşen ayarlar aktarılır.
- **Kaldırmak için** önce **… → Panel → Tüm sekmeleri sıfırla** seçeneğini kullan. Uygulamadan çık, Chrome yardımcısını kaldır ve uygulamayı sil. Yerel mesajlaşma kaydını da silebilirsin. Dosya yolu `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/local.sekmesesleri.desktop.json` şeklindedir.

## Testler

Node.js 22 veya üstü kuruluysa proje klasöründe `./test.sh` çalıştır. Swift testleri uygulama keşfini, izin durumlarını, oynatıcı komutlarını, yapay stereo örneklerin ses düzeyini ve paneli denetler. Test sırasında gerçek bir oynatıcıya komut gönderilmez. JavaScript testleri Chrome API’lerini taklit ederek ses denetimini ve sekme geçişlerini kontrol eder. Derleme çıktıları `build/` altında kalır.
