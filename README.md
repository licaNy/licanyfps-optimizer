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

## 🛡️ Güvenli mi?

- Değişiklik yapmadan önce **geri yükleme noktası** oluşturur.
- Yaptığı her değişikliği yedekler; **"Tümünü geri al"** ile birebir eski haline döner.
- **Windows Defender'a, çekirdek yalıtımına ve Microsoft Edge'e dokunmaz.** Anti-cheat'ler sorunsuz çalışır.
- Kodun tamamı bu sayfadaki `licany.ps1` dosyasında; herkes açıp okuyabilir.

> Bazı antivirüsler optimizasyon programlarını "şüpheli" olarak işaretleyebilir, çünkü bu programlar servisleri kapatır ve Windows ayarlarını değiştirir. Antivirüsünü kapatmana gerek yok; program Windows Defender açıkken çalışır.

## Gereksinimler

Windows 10 veya Windows 11 (64 bit)
