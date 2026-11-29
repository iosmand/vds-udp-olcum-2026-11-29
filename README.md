# VDS gelen UDP paket hızı ölçümü (29.11.2026)

Teknik ölçüm raporu ve ham kayıtlar. Amaç: bir VDS sunucuya **gelen** UDP trafiğinin saniyede yaklaşık
1650 pakette kesildiğini, kesintinin sunucunun içinde değil sunucuya ulaşmadan önce olduğunu, tekrar
edilebilir biçimde göstermek. Dosyalar hiç değiştirilmeden yayınlanmıştır (IP adresleri dahil).

İlgili destek talebi: **#LDF-300897** (müşterinin beyanına göre sağlayıcı, filtre ayarında değişiklik
yapamayacağını yazılı olarak bildirmiştir; bu yazışma bu depoda değildir).

## 1. Ölçülen sistem

| | |
|---|---|
| Sunucu | VDS, IPv4 `89.251.18.56/25`, ağ geçidi `89.251.18.1`, ana bilgisayar adı `89-251-18-56.verisunucu.net` |
| Sanallaştırma | VMware (`systemd-detect-virt` = vmware), sanal ağ kartı `ens192`, sürücü `e1000e` |
| İşletim sistemi | Debian GNU/Linux 13, çekirdek 6.12.118+deb13-amd64, 4 vCPU AMD EPYC 7H12, 3,9 GB RAM |
| Sunucudaki güvenlik duvarı | nftables servisi `inactive`; yalnızca Tailscale'in kendi kuralları var, giriş politikası `accept` (bkz. `00-environment.txt`, `sudo nft list ruleset` çıktısı). Sunucu hiçbir trafiği düşürmüyor. |
| İstemci | Ev bağlantısı, Linux, iperf 3.22.1, dış IP `46.197.153.2` (iperf3 kayıtlarında görünür) |
| Araç | iperf3 (sunucuda 3.18, Debian paketi), port 5201 tcp/udp |

Saatler: her iki tarafta NTP senkron (`NTPSynchronized=yes`). Zamanlar UTC'dir (Türkiye saati = UTC+3).

## 2. Yöntem

Her test 10 saniyedir. İstemci, sabit bir hızda paket gönderir (`iperf3 -u -b HIZ -l BOYUT`).
Paket hızı = bit hızı / (8 × paket boyu); ör. 19,2 Mbit/s / (8 × 1200 B) = 2000 paket/s.

Sunucuda `server-capture.sh` çalışır ve **her testten önce ve sonra** sunucunun kendi çekirdek
sayaçlarını kaydeder:

- `ip -s -s link` ve `/proc/net/dev`: ağ kartına (ens192) gelen paket sayısı, hata, düşürme, kaçırma,
- `ethtool -S`: sanal kartın kendi sayaçları (`rx_missed_errors`, `rx_no_buffer_count`),
- `/proc/net/snmp`: UDP katmanı (`InDatagrams`, `InErrors`, `RcvbufErrors`),
- `/proc/net/softnet_stat`: çekirdek kuyruğu (backlog) taşma sayısı,
- iperf3'ün sunucu tarafı raporu (`test-N-server.json`).

Mantık: bir paket sunucunun ağ kartına ulaşırsa `nic_rx` sayacı artar. Paket sunucunun içinde
düşerse (kart, çekirdek, soket tamponu) ilgili hata sayacı artar. Gönderilen paket ne `nic_rx`'de
ne de bir hata sayacında görünmüyorsa, paket sunucuya **hiç ulaşmamıştır**.

Ayrıca 30 saniyelik boşta ölçüm (test yokken) arka plan trafiğini gösterir: ~45 paket/s
(Tailscale, ARP vb.).

## 3. Sonuçlar

`python3 analyze.py server/udp-evidence-20261129T174503Z client/udp-client` çıktısı
(`analysis.txt`):

| Test (10 s) | Gönderilen | Kayıp | Kayıp % | Ulaşan/s | Kart rx Δ | UDP In Δ | Sunucu içi düşürme |
|---|---:|---:|---:|---:|---:|---:|---:|
| UDP gelen 500 pps, 1200 B | 5001 | 0 | 0,0 | 499 | 5629 | 5052 | 0 |
| UDP gelen 1000 pps, 1200 B | 10001 | 0 | 0,0 | 999 | 10620 | 10005 | 0 |
| UDP gelen 1500 pps, 1200 B | 15001 | 0 | 0,0 | 1498 | 15587 | 15002 | 0 |
| UDP gelen 2000 pps, 1200 B | 20002 | 3495 | 17,5 | **1648** | 17121 | 16508 | 0 |
| UDP gelen 3000 pps, 1200 B | 30003 | 13485 | 44,9 | **1649** | 17102 | 16513 | 0 |
| UDP gelen 5000 pps, 1200 B | 50005 | 41242 | 82,5 | **874** | 9514 | 8785 | 0 |
| UDP gelen 3000 pps, **200 B** | 30002 | 13486 | 45,0 | **1650** | 17208 | 16516 | 0 |
| UDP giden 5000 pps (sunucu → istemci) | 50078 | 0 | 0,0 | 5007 | 618 | 14 | 0 |
| TCP gelen | 124,7 Mbit/s | | | | **199156** | 13 | 0 |

## 4. Değerlendirme

1. **Sınır paket sayısında, bant genişliğinde değil.** 1200 baytlık paketle (~16 Mbit/s) ve
   200 baytlık paketle (~2,6 Mbit/s) sunucuya ulaşan paket sayısı aynı: saniyede ~1650.
2. **Sınırın üstünde kayıp artıyor.** 5000 pps gönderildiğinde ulaşan paket sayısı ~874/s'ye
   düşüyor: aşırı trafik daha sert kesiliyor (bir paket hızı sınırlayıcısının, "policer", tipik davranışı).
3. **Paketler sunucuya ulaşmıyor.** Her UDP testinde kart rx artışı ≈ ulaşan paket + arka plan
   (~450 paket/10 s). Kart, çekirdek ve UDP katmanındaki bütün düşürme sayaçları **0**. Kaybolan
   paketler sunucunun hiçbir sayacında görünmüyor.
4. **Sunucu ve sanal kart yeterli.** Aynı kart, aynı yoldan gelen TCP testinde 10 saniyede
   199.156 paket (~20.000 paket/s) aldı; bu, UDP'de ulaşan miktarın ~12 katıdır. Sunucudan dışarı
   5000 pps UDP kayıpsız gitti; yani istemci tarafı da bu hızı alabiliyor.
5. **Sunucuda filtre yok.** nftables kapalı, kural setinde UDP'yi kısıtlayan kural yok, giriş
   politikası `accept`.

Sonuç: Gelen UDP paketleri, sunucunun sanal ağ kartına varmadan önce, müşterinin erişimi dışında
kalan bir noktada (sağlayıcı ağı veya sanallaştırma katmanı) saniyede ~1650 paket ile sınırlanıyor.

**Sınırlar (dürüstlük notu):** Ölçüm tek bir kaynak ağdan (ev bağlantısı) yapılmıştır. Bu ölçüm,
sınırlamanın sağlayıcının ağında mı yoksa VMware ana makinesinde mi olduğunu ayırt edemez; ikisi de
müşterinin yönetiminde değildir. Ev hattının yukarı yönde UDP'yi kısıtlama ihtimali için bkz. madde 4
(TCP aynı yolda ~20.000 pps) ve aynı gün aynı ev hattından başka bir sağlayıcıdaki sunucuya 4000 ve
8000 pps UDP'nin kayıpsız ulaştığı önceki ölçüm (bu pakette yer almıyor). Bağımsız doğrulama için
testin **başka bir kaynak ağdan** tekrarlanması önerilir (bölüm 6).

## 5. Dosyalar ve bütünlük

| Yol | İçerik |
|---|---|
| `server/udp-evidence-20261129T174503Z.tar.gz` | Sunucunun ürettiği orijinal arşiv, değiştirilmedi. SHA256 `ff02ba2cb8d12f18a47f63ab7c817fe87f8101022201d0d8b88848348b755a8f` (sunucuda üretildiği anda ekrana yazılan değer) |
| `server/udp-evidence-20261129T174503Z/` | Aynı arşivin açılmış hali; içindeki `SHA256SUMS` sunucuda üretildi |
| `client/udp-client-20261129T174503Z.tar.gz` | İstemcinin orijinal kayıtları (dosya zamanları arşivde korunur) |
| `client/udp-client/` | Açılmış hali, `SHA256SUMS` istemcide üretildi |
| `server-capture.sh`, `client-test.sh`, `analyze.py` | Ölçüm ve analiz betikleri (ölçümde kullanılanlarla aynı) |
| `analysis.txt` | `analyze.py` çıktısı |
| `TIMESTAMPS.txt` | Her dosyanın orijinal değiştirilme zamanı (git dosya zamanlarını saklamaz; asıl kaynak tar arşivleridir) |

Doğrulama:

```bash
sha256sum server/udp-evidence-20261129T174503Z.tar.gz
(cd server/udp-evidence-20261129T174503Z && sha256sum -c SHA256SUMS)
(cd client/udp-client && sha256sum -c SHA256SUMS)
tar tvzf server/udp-evidence-20261129T174503Z.tar.gz   # dosya zamanları
```

Zaman çizelgesi (UTC, 29.11.2026): 17:45:03 sunucu ölçümü başladı; 17:45:09 ortam kaydı;
17:45:39-17:47:52 dokuz test; 17:47:52 SHA256SUMS ve arşiv.

## 6. Tekrar etme

Gerekenler: ölçülecek sunucuda bash, iproute2, ethtool, iperf3 (`apt install iperf3 ethtool`), port
5201'in açık olması; istemcide Linux, iperf3 ≥ 3.7, tracepath.

1. Sunucuda: `bash server-capture.sh 9` (sudo şifresini bir kez sorar, yalnızca güvenlik duvarı
   kurallarını yazdırmak için; 30 s boşta ölçer, sonra istemciyi bekler).
2. İstemcide: `bash client-test.sh SUNUCU_IP ./sonuc` (yaklaşık 3 dakika; sunucu hazır değilse bekler).
3. Sunucuda üretilen `~/udp-evidence-*.tar.gz` dosyasını alın, açın ve
   `python3 analyze.py udp-evidence-*/ ./sonuc` çalıştırın.

Betikler sunucuda hiçbir ayarı değiştirmez; yalnızca okur ve her test için bir kez iperf3 sunucusu açar.
