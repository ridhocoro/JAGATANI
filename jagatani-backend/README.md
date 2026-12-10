# JagaTani AI & Decision Backend

Backend Machine Learning dan Sistem Pakar untuk **JagaTani - Smart Agriculture IoT**.
Menyediakan layanan inferensi prediktif dan keputusan cerdas untuk 3 fitur utama:

- **F-01**: Prediksi kelembaban tanah 24 jam ke depan (*Random Forest Regressor Multi-Output* + Prakiraan Cuaca Open-Meteo).
- **F-02**: Klasifikasi keputusan irigasi biner: perlu / tidak perlu disiram (*Random Forest Classifier*, kelas seimbang, ada status "tidak yakin").
- **F-03**: Rekomendasi pemupukan berbasis Sistem Pakar (*Rule-Based Expert System* SNI/BPTP/Kementan RI) terisolasi di berkas konfigurasi `app/aturan/pemupukan.json`.

---

## 1. Persyaratan Sistem
- Python 3.10+
- Virtualenv (opsional namun disarankan)

## 2. Instalasi Dependensi
```bash
cd jagatani-backend
python -m pip install -r requirements.txt
```

## 3. Menjalankan Generator Data & Pelatihan Model
Untuk menghasilkan data sintetis realistis iklim tropis dan melatih model:
```bash
# 1. Generate log sensor simulasi (90 hari x 24 jam x 3 zona)
python -m app.data.generator

# 2. Pembersihan & pemisahan data 70/15/15 berdasarkan waktu (jeda 24 jam)
python -m app.data.preprocess

# 3. Latih F-01 (Prediksi 24 Jam)
python -m app.ml.latih_kelembaban

# 4. Latih F-02 (Klasifikasi Keputusan Irigasi)
python -m app.ml.latih_irigasi
```

Detail X, y, dan hasil: lihat `../docs/MODEL_DATA.md`.

Untuk demo tanpa sensor fisik (menyalin 48 jam data simulasi ke waktu sekarang):
```bash
python -m app.data.replay_ke_sekarang
```

## 4. Menjalankan Server API FastAPI
```bash
python -m uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```
Akses dokumentasi interaktif Swagger UI di:
`http://localhost:8000/docs`

## 5. Ringkasan Endpoint API

### 0. Kirim data sensor (agar model memakai kondisi lahan terbaru)
- **Metode**: `POST` `/sensor`, body: `zona_id`, `kelembaban_tanah`, opsional `suhu_udara`, `kelembaban_udara`, `curah_hujan`, `timestamp`.
- `GET /sensor/status?zona=zone_a` menunjukkan jumlah jam riwayat, umur data, dan apakah siap diprediksi.
- Opsional: `JAGATANI_MQTT_BROKER=host` (dengar Zigbee2MQTT langsung) dan `JAGATANI_PENJADWAL=1` (evaluasi F-02 tiap 15 menit).

### 1. F-01: Prediksi Kelembaban 24 Jam
- **Metode**: `GET`
- **Path**: `/prediksi/kelembaban?zona=zone_a`
- **Output**: Array 24 jam dengan batas ketidakpastian (±1 RMSE) dan prakiraan hujan per jam.

### 2. F-02: Klasifikasi Keputusan Irigasi
- **Metode**: `POST`
- **Path**: `/keputusan/irigasi`
- **Body**:
  ```json
  {
    "zona_id": "zone_a",
    "kelembaban_tanah": 29.5
  }
  ```
  Semua field selain `zona_id` opsional (menimpa pembacaan sensor terakhir bila diisi).
- **Output**: Keputusan (`perlu` / `tidak_perlu` / `tidak_yakin`), skor, alasan, dan `masukan_model` (nilai X yang dipakai).

### 3. F-03: Rekomendasi Pemupukan
- **Metode**: `GET`
- **Path**: `/rekomendasi/pemupukan?zona=zone_a`
- **Output**: Rekomendasi pemupukan, status pengapuran, status penundaan akibat hujan/tanah kering, dan sumber aturan resmi.

---

## 6. Menjalankan Pengujian
```bash
python -m pytest -v
```
- `S-01`: MAE F-01 <= 5.0 poin, lebih baik dari persistence; endpoint 24 titik dengan pita ketidakpastian.
- `S-02`: Recall F-02 >= 0.90 dan lebih tinggi dari aturan ambang; tanah kering = perlu, tanah basah = tidak perlu, hujan menunda.
- `S-03`: Tanpa prakiraan hujan, F-02 `tidak_yakin`; fitur saat latih dan saat prediksi identik.
- `S-04`/`S-05`: F-03 memicu peringatan pH di luar rentang dan menunda pemupukan saat hujan lebat.
- `S-06`: Zona tanpa data = `data_belum_cukup`; data usang = `data_usang`.

## Topik MQTT sensor di backend

Listener (`app/data/ingest.py`) subscribe ke topik di env `MQTT_SENSOR_TOPIC` (dipisah koma). Bawaan: `jagatani/sensor/#,zigbee2mqtt/sensor_lahan`.
Payload minimal `{"soil_moisture": 26}` atau `{"zona_id":"zone_a","kelembaban_tanah":26}`. Jika nama zona tidak ada di topik/payload, dipakai `DEFAULT_ZONA` (bawaan `zone_a`).
Suhu dan kelembaban udara diambil dari Open-Meteo bila tidak dikirim sensor. Maksimal 1 data per zona per menit dari listener.
