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
- Pita ketidakpastian di aplikasi = prediksi ± RMSE pada jam yang sama.

## 3. F-02: Random Forest Classifier

- **Tujuan:** perlu / tidak perlu irigasi dalam 6 jam ke depan.
- **X:** 19 fitur yang sama dengan F-01.
- **y:** 1 jika kelembaban tanah turun di bawah ambang tanaman dalam 6 jam ke depan **dan** hujan nyata 6 jam ke depan < 1 mm; selain itu 0.
- **Keputusan:** skor >= 0.50 = perlu; 0.35 sampai 0.50 = tidak yakin; di bawahnya tidak perlu. Skor adalah proporsi suara pohon, **bukan probabilitas terkalibrasi**.
- **Aturan pengaman:** kelembaban <= ambang - 15 poin dan prakiraan hujan 6 jam < 1 mm langsung "perlu" (ditandai `sumber_keputusan: aturan_pengaman`).
- **Hasil uji (data simulasi, 103 kasus "perlu" dari 879):**

| Model | Precision | Recall | F1 |
|---|---|---|---|
| Aturan ambang sederhana | 0.856 | 0.748 | 0.798 |
| Logistic Regression | 0.944 | 0.981 | 0.962 |
| **Random Forest (dipakai)** | 0.805 | 0.961 | 0.876 |

  Pada data simulasi ini Logistic Regression sedikit lebih baik daripada Random Forest. Random Forest tetap dipakai karena keputusan tim memakai satu keluarga model; hal ini dicatat di `metrics_f02.json` (`alasan_pemilihan`).
- **Catatan data:** proporsi kelas "perlu" berbeda antar bagian data (train 27.8%, validasi 4.3%, uji 11.7%) karena pembagian berdasarkan waktu. Validasi hanya 38 kasus positif, sehingga ambang tidak dituning di situ (tetap 0.50).

## 4. Contoh satu baris: dari data ke keluaran

Lihat `contoh_masukan_keluaran` di `app/ml/model/metrics_f01.json` dan `metrics_f02.json` (satu baris data uji lengkap dengan X, y aktual, dan keluaran model). Contoh F-02 (zone_a, cabai): kelembaban 40.85% (ambang 45%, selisih -4.15), turun sekitar 1 poin per jam, tanpa hujan, skor 0.999, keputusan **perlu**, dan y aktual = 1.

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
2. Prakiraan hujan di data latih disimulasikan dari hujan masa depan + galat; di produksi memakai Open-Meteo asli.
3. Skor F-02 bukan probabilitas terkalibrasi.
4. Fitur diagnosa tanaman (kamera) di aplikasi masih tampilan contoh, belum memakai model.


## Uji tanpa fitur prakiraan hujan (cek kebocoran)

Fitur `prakiraan_hujan_6j/24j` di data simulasi dibuat dari hujan masa depan plus galat, sehingga bisa membuat skor terlalu bagus. Untuk memeriksa, F-02 dilatih ulang tanpa kedua fitur itu (pembagian data dan model sama, 103 kasus positif di data uji):

| Fitur | Precision | Recall | F1 |
|---|---|---|---|
| 19 fitur (dipakai) | 0.82 | 0.97 | 0.89 |
| 17 fitur, tanpa prakiraan hujan | 0.74 | 0.96 | 0.84 |

Selisihnya kecil (recall hampir sama, presisi turun ±8 poin), jadi model tidak bergantung pada prakiraan. Di lapangan prakiraan berasal dari Open-Meteo, dan aturan hujan tetap dijaga oleh aturan pengaman. Angka ini dari data simulasi, bukan bukti performa di lapangan.
