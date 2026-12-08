# LicanyFPS Optimizer

Windows'u tek tıkla oyuna hazırlayan **ücretsiz** optimizasyon aracı.
Daha fazlası mı lazım? Bilgisayarına özel tam optimizasyon için 👉 [licanyfps.com](https://licanyfps.com)

## 🚀 Nasıl açılır?

Kurulum yok, dosya indirme yok:

1. Klavyede **Win + R** tuşlarına bas, `powershell` yaz, **Enter**'a bas.
2. Açılan pencereye şu satırı yapıştır ve **Enter**'a bas:

```powershell
irm https://raw.githubusercontent.com/licaNy/licanyfps-optimizer/main/licany.ps1 | iex
```

3. "Değişiklik yapmasına izin veriyor musun?" penceresinde **Evet** de. Program açılır.

Her açılışta en son sürüm otomatik gelir, ayrıca güncellemen gerekmez.

## ⚡ Neler yapıyor?

| | |
|---|---|
| 🎮 **Oyun modu** | Gereksiz arka plan servislerini kapatır; performans ve gecikme ayarlarını uygular. Ekran kartı, ağ ve USB denetleyicilerinde MSI modunu açar; görsel efektleri performansa ayarlar. |
| 💼 **Oyun + İş modu** | Yazıcı, Office ve iş programları çalışmaya devam ederken sistemi hızlandırır. |
| ⏱️ **Gecikme testi** | Sistem gecikmesini ölçer, optimizasyondan önce ve sonra karşılaştırır. Farenin gerçek Hz değerini ölçer. |
| 🔧 **Sürücüler** | Eksik ve sorunlu sürücüleri bulur. AMD'de anakartına uygun chipset sayfasını açar; Intel'de Driver & Support Assistant'ı kurar. |
| 🖥️ **Ekran kartı** | Canlı sıcaklık, kullanım ve saat hızı izleme. Ekran görüntüleriyle adım adım **NVIDIA ayar rehberi** (Denetim Masası + Profile Inspector). |
| 📦 **Programlar** | Steam, Discord, Chrome, OBS ve 30'dan fazla programı tek tıkla kurar. |
| 🔥 **Stres testi** | FurMark, OCCT, Cinebench ve Prime95 ile sistemini test et. |
| 🧹 **Araçlar** | Geçici dosya, shader önbelleği ve DNS temizliği, sistem onarımı. |
| 🔄 **Windows Update** | Kapalı, sadece güvenlik ya da varsayılan; istediğin gibi. |

## 🔍 Oyun modu neleri değiştirir?

Ayar paketi şifreli gömülüdür, değerleri paylaşılmaz. Ama neye dokunduğu açıktır:

| Alan | Ne yapılır |
|---|---|
| **Arka plan servisleri** | Oyun oynarken gereksiz olan Windows servisleri kapanır (yazıcı, tarayıcı, dosya paylaşımı, arama dizini, konum, telemetri gibi). |
| **İşlemci zamanlaması** | Windows'un ön plandaki oyuna öncelik vermesi, multimedya ve oyun profilleri, güç kısıtlamasının kapatılması. |
| **Ekran kartı ve DirectX** | GPU zamanlaması, DirectX kare gecikmesi, çoklu düzlem kaplaması (MPO). NVIDIA sürücü gecikme ayarları sadece NVIDIA kartlarda uygulanır. |
| **Ağ** | Ağ kartı başına TCP gecikme ayarları. |
| **Kesmeler (MSI modu)** | Ekran kartı, ağ kartı ve USB denetleyicilerinde, cihaz destekliyorsa MSI modu ve yüksek kesme önceliği. Depolama denetleyicilerine dokunulmaz. |
| **Açılış ayarları** | Windows zamanlayıcı ayarları. BitLocker açıksa atlanır; dizüstünde pil ömrünü etkileyen ayar uygulanmaz. |
| **Telemetri ve öneriler** | Veri toplama, reklam ve öneriler kapanır. |
| **Game Bar / Game DVR** | Arka planda sürekli yapılan oyun kaydı kapanır. |
| **Masaüstü** | Görsel efektler performansa ayarlanır (yazı tipi düzeltme ve küçük resimler açık kalır), klasik sağ tık menüsü açılır. |
| **OneDrive** | Kaldırılır. Dosyaların silinmez, buluttakiler onedrive.com'da durur. |
| **Windows Update** | Senin seçimine göre: kapalı, sadece güvenlik ya da varsayılan. |

**Dokunulmayanlar:** Windows Defender, çekirdek yalıtımı, Microsoft Edge, BIOS, güç planı. Ses ve internet bağlantısı çalışmaya devam eder.

Yapılan her değişikliğin eski değeri `C:\ProgramData\LicanyFPS\state.json` dosyasına yedeklenir. "Tümünü geri al" bu yedekten birebir geri yükler (OneDrive hariç; isteyen Microsoft Store'dan yeniden kurar).

## 🛡️ Güvenli mi?

- Değişiklik yapmadan önce **geri yükleme noktası** oluşturur.
- Yaptığı her değişikliği yedekler; **"Tümünü geri al"** ile birebir eski haline döner.
- **Windows Defender'a, çekirdek yalıtımına ve Microsoft Edge'e dokunmaz.** Anti-cheat'ler sorunsuz çalışır.
- Kodun tamamı bu sayfadaki `licany.ps1` dosyasında; herkes açıp okuyabilir.

> Bazı antivirüsler optimizasyon programlarını "şüpheli" olarak işaretleyebilir, çünkü bu programlar servisleri kapatır ve Windows ayarlarını değiştirir. Antivirüsünü kapatmana gerek yok; program Windows Defender açıkken çalışır.

## Gereksinimler

Windows 10 veya Windows 11 (64 bit)
