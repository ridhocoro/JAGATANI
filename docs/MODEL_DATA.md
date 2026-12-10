# Data & Model Jaga Tani: X, y, dan alur ke aplikasi

Dokumen ini menjawab catatan dosen: data mana yang dipakai model, apa X dan y Random Forest, dan bagaimana model tersambung ke aplikasi.

> **Catatan jujur:** semua data latih adalah **data simulasi** (`app/data/generator.py`, seed 42). Angka MAE/recall di bawah adalah hasil pada data simulasi, bukan bukti akurasi di lahan nyata.

## 1. Data mentah dan kolom yang dipakai

Tabel `sensor_logs` (90 hari x 24 jam x 3 zona = 6.480 baris bersih):

| Kolom | Dipakai model? | Keterangan |
|---|---|---|
| `kelembaban_tanah` | Ya, F-01 dan F-02 (X dan basis y) | sensor tanah (%) |
| `suhu_udara`, `kelembaban_udara` | Ya (X) | sensor udara |
| `hujan` (0/1), `curah_hujan` (mm) | Ya (X: `hujan_sekarang`, `hujan_3j`) | sensor hujan |
| `prakiraan_hujan_6j/24j` | Ya (X) | Open-Meteo saat jalan; di data simulasi = hujan masa depan + galat prakiraan |
| `timestamp` | Ya (X: jam dalam sehari) | |
| `zona_id` | Ya, lewat ambang tanaman | cabai 45%, tomat 50%, sayuran daun 55% |
| `ph_tanah` | Tidak (hanya F-03 sistem pakar) | |
| `suhu_tanah`, `intensitas_cahaya`, `status_pompa` | Tidak dipakai | |

## 2. F-01: Random Forest Regressor (multi-output)

- **Tujuan:** prediksi kelembaban tanah 24 jam ke depan.
- **y (24 keluaran):** `kelembaban_tanah` pada jam t+1 sampai t+24. Model dilatih memprediksi *perubahan* (y - kelembaban sekarang), lalu ditambah kembali ke nilai sekarang.
- **X (19 fitur):**

| Kelompok | Fitur |
|---|---|
| Kondisi sekarang | `kelembaban_tanah`, `suhu_udara`, `kelembaban_udara`, `hujan_sekarang` |
| Riwayat tanah | `soil_lag1/3/6/12/24`, `soil_roll6`, `soil_roll24`, `soil_diff3` |
| Hujan | `hujan_3j`, `prakiraan_hujan_6j`, `prakiraan_hujan_24j` |
| Waktu | `hour_sin`, `hour_cos` |
| Tanaman | `ambang_siram`, `selisih_ambang` |

- **Pembanding:** persistence (tebak nilai tetap) dan Linear Regression dengan X yang sama. Linear Regression hanya pembanding, tidak dipakai di aplikasi.
- **Hasil uji (data simulasi), MAE rata-rata 24 jam:** persistence 4.65, Linear Regression 3.62, **Random Forest 2.80** (RMSE 5.79). Galat naik dengan jam: sekitar 0.76 di jam ke-1 dan 3.85 di jam ke-24.
- **Catatan ablasi F-01:** F-01 masih memakai `prakiraan_hujan_6j/24j`. Tanpa kedua fitur itu MAE naik dari 2.80 ke 4.07 (RMSE 5.79 ke 7.90; MAE jam ke-24 3.85 ke 6.97). Karena prakiraan di data simulasi dibuat dari hujan masa depan, MAE 2.80 kemungkinan **terlalu optimis** dibanding memakai prakiraan Open-Meteo asli. Angka 4.07 lebih aman dipakai sebagai perkiraan konservatif. Model produksi F-01 tetap memakai prakiraan (di lapangan prakiraan Open-Meteo asli membawa informasi, dan tanpanya prediksi tidak naik sebelum hujan). Kedua angka dilaporkan: `metrics_f01.json` menyimpan `ablasi_tanpa_prakiraan` dan API `/prediksi/kelembaban` menampilkan `mae_tanpa_prakiraan_hujan` di `evaluasi_model`.
- Pita ketidakpastian di aplikasi = prediksi ± RMSE pada jam yang sama.

## 3. F-02: Random Forest Classifier

- **Tujuan:** perlu / tidak perlu irigasi dalam 6 jam ke depan.
- **X (17 fitur):** sama dengan F-01 **tanpa** `prakiraan_hujan_6j` dan `prakiraan_hujan_24j`. Alasannya: di data simulasi prakiraan dibuat dari hujan masa depan yang juga menentukan label, jadi memakainya sebagai fitur membuat skor tidak jujur (lihat bagian ablasi).
- **y:** 1 jika kelembaban tanah turun di bawah ambang tanaman dalam 6 jam ke depan **dan** hujan nyata 6 jam ke depan < 1 mm; selain itu 0.
- **Aturan hujan (eksplisit, di luar model):** prakiraan hujan 6 jam >= 1 mm membuat keputusan "tidak perlu" (`sumber_keputusan: aturan_hujan`).
- **Keputusan:** skor >= 0.50 = perlu; 0.35 sampai 0.50 = tidak yakin; di bawahnya tidak perlu. Skor adalah proporsi suara pohon, **bukan probabilitas terkalibrasi**.
- **Aturan pengaman:** kelembaban <= ambang - 15 poin dan prakiraan hujan 6 jam < 1 mm langsung "perlu" (`sumber_keputusan: aturan_pengaman`).
- **Pemilihan model:** konfigurasi Random Forest (kedalaman 4/6/10) dipilih lewat validasi silang deret waktu pada 85% data awal; data uji dinilai sekali. Terpilih: `random_forest_kedalaman_10`. Hanya 5 lipatan dipakai dengan jumlah positif per lipatan [421, 493, 139, 14, 38], jadi hasilnya berisik.
- **Hasil uji (data simulasi, 103 kasus "perlu" dari 879):**

| Model | Precision | Recall | F1 |
|---|---|---|---|
| Aturan ambang sederhana | 0.856 | 0.748 | 0.798 |
| Logistic Regression | 0.773 | 0.990 | 0.868 |
| **Random Forest (dipakai)** | 0.744 | 0.961 | 0.839 |
| Sistem utuh: Random Forest + aturan hujan | 0.867 | 0.951 | 0.907 |

  Recall RF 0.961 memenuhi target produk >= 0.90. Ini dilaporkan sebagai hasil, bukan dipakai untuk menyetel model. Logistic Regression dan Random Forest berbeda tipis; LR sedikit unggul di data uji, RF unggul di PR-AUC validasi silang (0.932 vs 0.850). RF dipakai karena keputusan produk (satu keluarga dengan F-01), bukan karena paling akurat. Teks lengkapnya dibuat otomatis dari angka di `metrics_f02.json` (`alasan_pemilihan`).
- **Catatan data:** proporsi kelas "perlu" berbeda antar bagian data karena pembagian berdasarkan waktu (uji 11.7%). Karena positif di validasi hanya 38, ambang skor tidak dituning (tetap 0.50).

### Ablasi F-02 (data uji, ambang 0.50)

| Varian | Precision | Recall | F1 |
|---|---|---|---|
| RF, 17 fitur (dipakai) | 0.744 | 0.961 | 0.839 |
| RF, 19 fitur dengan prakiraan (**bocor**) | 0.833 | 0.971 | 0.897 |
| LR, 19 fitur dengan prakiraan (**bocor**) | 0.919 | 0.990 | 0.953 |
| RF tanpa fitur ambang (`selisih_ambang`, `ambang_siram`) | 0.535 | 0.971 | 0.690 |
| LR tanpa fitur ambang | 0.545 | 0.990 | 0.703 |

Baris "bocor" hanya pembanding, tidak dilaporkan sebagai hasil. **Batasan label:** label dibuat dari aturan ambang tanaman yang diterapkan ke kelembaban masa depan, sehingga F-02 sebagian besar belajar meniru aturan itu. Tanpa fitur ambang F1 turun ke sekitar 0.70. Jadi angka F-02 menunjukkan kemampuan meniru aturan di data simulasi, bukan kemampuan menebak kebutuhan siram nyata di lahan. Validasi dengan data sensor dan keputusan petani sesungguhnya masih diperlukan.

## 4. Contoh satu baris: dari data ke keluaran

Lihat `contoh_masukan_keluaran` di `app/ml/model/metrics_f01.json` dan `metrics_f02.json` (satu baris data uji lengkap dengan X, y aktual, dan keluaran model). Contoh F-02 (zone_a, cabai): kelembaban 40.52% (ambang 45%, selisih -4.48), tanpa hujan, skor 1.000, keputusan **perlu**, dan y aktual = 1.

## 5. Alur ke aplikasi (satu jalur yang sama)

```
Sensor Zigbee -> MQTT -> app Flutter (mqtt_service) --POST /sensor--> backend sensor_logs
                                  (atau gateway/skrip langsung ke POST /sensor)
Open-Meteo -> prakiraan hujan 6/24 jam
sensor_logs + prakiraan -> app/ml/fitur.py (fungsi tambah_fitur yang SAMA dengan saat latih)
   -> Random Forest F-01 -> GET /prediksi/kelembaban -> grafik di layar AI
   -> Random Forest F-02 -> POST /keputusan/irigasi  -> kartu keputusan, penjadwal, dan perintah pompa
```

- Penjadwal dan perintah pompa memanggil `keputusan_irigasi` yang sama dengan endpoint, jadi tidak ada aturan tersembunyi terpisah.
- Jika data sensor < 6 jam atau sudah > 3 jam tidak update, API membalas `data_belum_cukup` / `data_usang` dan tidak membuat prediksi.
- Jika Open-Meteo tidak terjangkau, F-02 menjawab `tidak_yakin` (tidak mengarang prakiraan).
- Jika backend tidak terjangkau, aplikasi menampilkan status offline, bukan angka palsu.
- Untuk demo tanpa sensor: `python -m app.data.replay_ke_sekarang` menyalin 48 jam data simulasi ke waktu sekarang (`sumber = replay_sintetis`); aplikasi menandainya sebagai **data contoh**.

## 6. Batasan yang perlu disebut saat presentasi

1. Data simulasi: hasil belum membuktikan performa di lahan.
2. Prakiraan hujan di data latih disimulasikan dari hujan masa depan + galat; di produksi memakai Open-Meteo asli. F-02 tidak memakainya sebagai fitur, F-01 memakainya (MAE kemungkinan optimis, lihat catatan ablasi F-01).
3. Label F-02 berasal dari aturan ambang, jadi skornya sebagian besar menunjukkan kemampuan meniru aturan (F1 sekitar 0.70 tanpa fitur ambang).
4. Skor F-02 bukan probabilitas terkalibrasi.
5. Fitur diagnosa tanaman (kamera) di aplikasi masih tampilan contoh, belum memakai model.

## Zona waktu

Seluruh waktu backend memakai **WIB (UTC+7)**: `app/main.py` mengatur `TZ=WIB-7` saat start. Alasannya, server Railway berjalan dalam UTC, sedangkan Open-Meteo diminta dalam `Asia/Jakarta` dan fitur jam (`hour_sin`/`hour_cos`) dilatih dari jam lokal. Tanpa pengaturan ini jendela prakiraan hujan 6/24 jam bergeser 7 jam. Data sensor yang tersimpan sebelum perubahan ini bertimestamp UTC, jadi sekitar 24 jam pertama setelah deploy riwayatnya bercampur.
