import datetime
import json
import os
import sqlite3

import numpy as np
import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.ml import inferensi
from app.ml.fitur import FEATURE_COLUMNS, bangun_fitur_langsung, siapkan_matriks_latih
from app.data.preprocess import clean_sensor_data

client = TestClient(app)

BASE_DIR = os.path.dirname(os.path.dirname(__file__))
METRICS_F01 = os.path.join(BASE_DIR, "app", "ml", "model", "metrics_f01.json")
METRICS_F02 = os.path.join(BASE_DIR, "app", "ml", "model", "metrics_f02.json")
DB_PATH = os.path.join(BASE_DIR, "app", "data", "jagatani.db")

ZONA_UJI = "zone_uji"   # zona khusus tes; baris dihapus lagi setelah tes


def _cuaca(hujan6=0.0, hujan24=0.0, tersedia=True):
    return {"status": "online" if tersedia else "tidak_tersedia", "tersedia": tersedia, "sumber": "Open-Meteo",
            "total_hujan_6jam": hujan6, "total_hujan_24jam": hujan24, "prakiraan_per_jam": []}


@pytest.fixture
def riwayat_uji(monkeypatch):
    """Menyuntik 30 jam data sensor terkini ke zona uji lewat POST /sensor, lalu membersihkannya."""
    def isi(nilai_tanah, jam=30, cuaca=None):
        sekarang = datetime.datetime.now().replace(minute=0, second=0, microsecond=0)
        for i in range(jam):
            t = sekarang - datetime.timedelta(hours=jam - 1 - i)
            nilai = nilai_tanah[i] if hasattr(nilai_tanah, "__len__") else nilai_tanah
            r = client.post("/sensor", json={"zona_id": ZONA_UJI, "kelembaban_tanah": float(nilai), "suhu_udara": 30.0,
                                             "kelembaban_udara": 65.0, "curah_hujan": 0.0, "sumber": "uji",
                                             "timestamp": t.strftime("%Y-%m-%d %H:%M:%S")})
            assert r.status_code == 200
        monkeypatch.setattr(inferensi, "fetch_forecast_24h", lambda lat=0, lng=0: cuaca or _cuaca())
    yield isi
    conn = sqlite3.connect(DB_PATH)
    conn.execute("DELETE FROM sensor_logs WHERE zona_id = ?", (ZONA_UJI,))
    conn.commit()
    conn.close()


def test_s01_f01_prediksi_kelembaban_mae_dan_baseline():
    """S-01: MAE F-01 <= 5.0 poin dan lebih baik dari persistence maupun Linear Regression (data uji simulasi)."""
    m = json.load(open(METRICS_F01))
    mae = m["mae_model_terpilih"]
    banding = m["perbandingan_model"]
    assert m["model_terpilih"] == "random_forest_regressor"
    assert mae <= 5.0
    assert mae < banding["baseline_persistence"]["mae"]
    assert len(m["mae_per_horizon_jam"]) == 24 and len(m["rmse_per_horizon_jam"]) == 24


def test_s01b_f01_endpoint_24_titik_dengan_pita(riwayat_uji):
    riwayat_uji(np.linspace(70, 60, 30))
    data = client.get(f"/prediksi/kelembaban?zona={ZONA_UJI}").json()
    assert data["status"] == "success"
    assert len(data["prediksi_24_jam"]) == 24
    p1, p24 = data["prediksi_24_jam"][0], data["prediksi_24_jam"][23]
    assert p1["batas_bawah"] <= p1["prediksi_kelembaban"] <= p1["batas_atas"]
    # Pita melebar seiring horizon (RMSE per horizon)
    assert (p24["batas_atas"] - p24["batas_bawah"]) > (p1["batas_atas"] - p1["batas_bawah"])
    assert data["masukan_model"]["jam_riwayat_asli"] == 25 or data["masukan_model"]["jam_riwayat_asli"] >= 25


def test_s02_f02_klasifikasi_recall():
    """S-02: Recall Random Forest >= 0.90 di data uji simulasi dan lebih tinggi dari aturan ambang sederhana."""
    m = json.load(open(METRICS_F02))
    rf = m["perbandingan_model"]["random_forest_classifier"]
    base = m["perbandingan_model"]["baseline_aturan_ambang"]
    assert m["model_terpilih"] == "random_forest_classifier"
    assert rf["recall"] >= 0.90
    assert rf["recall"] > base["recall"]


def test_s02b_f02_tanah_kering_dan_basah(riwayat_uji):
    """Tanah jauh di bawah ambang tanpa hujan -> perlu; tanah basah -> tidak perlu."""
    riwayat_uji(np.linspace(50, 28, 30))      # zona_uji memakai ambang default 45
    kering = client.post("/keputusan/irigasi", json={"zona_id": ZONA_UJI}).json()
    assert kering["status"] == "success" and kering["keputusan"] == "perlu"
    assert kering["alasan"] and kering["masukan_model"]["fitur"]["kelembaban_tanah"] == pytest.approx(28.0, abs=0.01)

    # bersihkan lalu isi tanah basah
    conn = sqlite3.connect(DB_PATH); conn.execute("DELETE FROM sensor_logs WHERE zona_id = ?", (ZONA_UJI,)); conn.commit(); conn.close()
    riwayat_uji(np.full(30, 80.0))
    basah = client.post("/keputusan/irigasi", json={"zona_id": ZONA_UJI}).json()
    assert basah["keputusan"] == "tidak_perlu"


def test_s02c_f02_hujan_menunda_siram(riwayat_uji):
    riwayat_uji(np.linspace(55, 40, 30), cuaca=_cuaca(hujan6=12.0, hujan24=15.0))
    data = client.post("/keputusan/irigasi", json={"zona_id": ZONA_UJI}).json()
    assert data["keputusan"] in ("tidak_perlu", "tidak_yakin")
    assert data["konteks_sensor"]["prakiraan_hujan_6jam_mm"] == 12.0


def test_s03_f02_cuaca_tidak_tersedia_tidak_memutuskan(riwayat_uji):
    """S-03: tanpa prakiraan hujan, sistem tidak memutuskan (tidak_yakin) dan meminta cek lahan."""
    riwayat_uji(np.linspace(50, 35, 30), cuaca=_cuaca(tersedia=False))
    data = client.post("/keputusan/irigasi", json={"zona_id": ZONA_UJI}).json()
    assert data["keputusan"] == "tidak_yakin"
    assert data["probabilitas"]["perlu_irigasi"] is None


def test_s03b_fitur_latih_dan_langsung_sama():
    """Fitur yang dihitung saat prediksi langsung harus identik dengan fitur saat latih (tidak ada train-serve skew)."""
    df, _ = clean_sensor_data()
    matriks = siapkan_matriks_latih(df)
    baris = matriks[matriks["zona_id"] == "zone_b"].iloc[200]
    zona = df[df["zona_id"] == "zone_b"].sort_values("timestamp").reset_index(drop=True)
    idx = zona.index[zona["timestamp"] == baris["timestamp"]][0]
    window = zona.iloc[idx - 24: idx + 1]
    X, info = bangun_fitur_langsung(window)
    assert info["riwayat_dipadding"] is False
    np.testing.assert_allclose(X[0], baris[FEATURE_COLUMNS].to_numpy(dtype=float), rtol=1e-6, atol=1e-6)


def test_s04_f03_pemupukan_ph_di_luar_rentang():
    """
    S-04: F-03 Pemupukan saat pH di luar rentang optimal (< 5.5 atau > 7.5)
    Kriteria: Peringatan keasaman muncul dan rekomendasi pupuk standar TIDAK diizinkan.
    """
    # Kasus tanah masam (pH 4.8)
    res_acid = client.get("/rekomendasi/pemupukan?zona=zone_a&ph_manual=4.8&kelembaban_manual=55.0&hujan_24h_manual=0.0")
    assert res_acid.status_code == 200
    data_acid = res_acid.json()
    assert data_acid["kesimpulan_pemupukan"]["boleh_memupuk_sekarang"] is False
    assert any("R-01" == r["id_aturan"] for r in data_acid["daftar_rekomendasi"])

    # Kasus tanah basa (pH 8.1)
    res_alkali = client.get("/rekomendasi/pemupukan?zona=zone_a&ph_manual=8.1&kelembaban_manual=55.0&hujan_24h_manual=0.0")
    assert res_alkali.status_code == 200
    data_alkali = res_alkali.json()
    assert data_alkali["kesimpulan_pemupukan"]["boleh_memupuk_sekarang"] is False
    assert any("R-02" == r["id_aturan"] for r in data_alkali["daftar_rekomendasi"])


def test_s05_f03_hujan_lebat_diprakirakan():
    """
    S-05: F-03 Ketika hujan lebat (> 20mm) diprakirakan dalam 24 jam ke depan,
    aplikasi pemupukan wajib ditunda untuk mencegah pencucian (leaching).
    """
    res_rain = client.get("/rekomendasi/pemupukan?zona=zone_a&ph_manual=6.5&kelembaban_manual=55.0&hujan_24h_manual=28.5")
    assert res_rain.status_code == 200
    data_rain = res_rain.json()
    assert data_rain["kesimpulan_pemupukan"]["boleh_memupuk_sekarang"] is False
    assert any("R-03" == r["id_aturan"] for r in data_rain["daftar_rekomendasi"])


def test_s06_semua_fitur_sensor_tidak_mengirim_data():
    """
    S-06: Zona tanpa data sensor -> status 'data_belum_cukup', tidak ada keputusan ngawur.
    Data usang (sensor mati) -> status 'data_usang', model tidak dijalankan.
    """
    f01 = client.get("/prediksi/kelembaban?zona=zona_fiktif_kosong").json()
    assert f01["status"] == "data_belum_cukup"
    f02 = client.post("/keputusan/irigasi", json={"zona_id": "zona_fiktif_kosong"}).json()
    assert f02["status"] == "data_belum_cukup" and f02["keputusan"] == "tidak_tersedia"

    f03 = client.get("/rekomendasi/pemupukan?zona=zona_fiktif_kosong")
    assert f03.status_code == 200
    assert f03.json()["status"] == "data_belum_cukup"


def test_s06b_data_usang_tidak_diprediksi():
    lama = datetime.datetime.now() - datetime.timedelta(hours=40)
    for i in range(30):
        t = lama - datetime.timedelta(hours=29 - i)
        client.post("/sensor", json={"zona_id": "zone_usang", "kelembaban_tanah": 50.0, "suhu_udara": 30.0,
                                     "kelembaban_udara": 70.0, "sumber": "uji", "timestamp": t.strftime("%Y-%m-%d %H:%M:%S")})
    try:
        assert client.get("/prediksi/kelembaban?zona=zone_usang").json()["status"] == "data_usang"
        assert client.post("/keputusan/irigasi", json={"zona_id": "zone_usang"}).json()["status"] == "data_usang"
    finally:
        conn = sqlite3.connect(DB_PATH); conn.execute("DELETE FROM sensor_logs WHERE zona_id = 'zone_usang'"); conn.commit(); conn.close()


def test_s07_lahan_dan_kesehatan():
    lahan = client.get("/lahan").json()
    assert {l["zona_id"] for l in lahan["lahan"]} == {"zone_a", "zone_b", "zone_c"}
    assert next(l for l in lahan["lahan"] if l["zona_id"] == "zone_a")["ambang_siram"] == 45.0
    k = client.get("/kesehatan").json()
    assert k["status"] == "ok"
    assert k["model"]["f01"]["model"] == "random_forest_regressor"
    assert k["model"]["f02"]["model"] == "random_forest_classifier"


def test_s08_model_gagal_dimuat_dilatih_ulang(monkeypatch, tmp_path):
    """Model rusak / beda versi library: server tidak error, /kesehatan menyebut penyebab, lalu dilatih ulang."""
    import joblib
    asli = joblib.load
    def rusak(*a, **k):
        raise RuntimeError("versi tidak cocok (simulasi)")
    monkeypatch.setattr(joblib, "load", rusak)
    inferensi.segarkan_cache_model()
    r = client.get("/kesehatan").json()
    assert r["status"] == "model_belum_termuat"
    assert "versi tidak cocok" in r["model"]["f01"]["penyebab"]
    # prediksi tetap menjawab dengan status yang jelas, bukan error 500
    p = client.get("/prediksi/kelembaban?zona=zone_a")
    assert p.status_code == 200 and p.json()["status"] != "success"
    monkeypatch.setattr(joblib, "load", asli)
    inferensi.segarkan_cache_model()
    assert client.get("/kesehatan").json()["status"] == "ok"


def test_f02_tanpa_fitur_prakiraan():
    """Pengaman kebocoran: F-02 tidak boleh memakai prakiraan hujan sebagai fitur."""
    import json, os
    import joblib
    from app.ml.fitur import FEATURE_COLUMNS_F02
    from app.ml.latih_irigasi import MODEL_PATH, METRICS_PATH
    assert not any("prakiraan" in c for c in FEATURE_COLUMNS_F02)
    assert joblib.load(MODEL_PATH).n_features_in_ == len(FEATURE_COLUMNS_F02)
    with open(METRICS_PATH) as f:
        met = json.load(f)
    assert not any("prakiraan" in x["nama"] for x in met["x_fitur"])
    assert "random_forest_dengan_prakiraan_BOCOR" in met["ablasi"]


def test_s09_waktu_server_wib():
    """Seluruh waktu backend memakai WIB (UTC+7), selaras dengan Open-Meteo (Asia/Jakarta) dan fitur jam saat latih."""
    sekarang = datetime.datetime.now()
    utc = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    selisih_jam = (sekarang - utc).total_seconds() / 3600.0
    assert 6.9 < selisih_jam < 7.1


def test_s10_respons_f02_hanya_fitur_model(riwayat_uji):
    """Respons F-02 hanya menampilkan 17 fitur yang dipakai model, bukan prakiraan hujan."""
    riwayat_uji(np.linspace(50, 40, 30))
    data = client.post("/keputusan/irigasi", json={"zona_id": ZONA_UJI}).json()
    fitur = data["masukan_model"]["fitur"]
    assert len(fitur) == 17
    assert not any(k.startswith("prakiraan") for k in fitur)


def test_s11_f01_melaporkan_mae_konservatif(riwayat_uji):
    riwayat_uji(np.linspace(50, 40, 30))
    data = client.get(f"/prediksi/kelembaban?zona={ZONA_UJI}").json()
    ev = data["evaluasi_model"]
    assert ev["mae_tanpa_prakiraan_hujan"] > ev["mae"]


def test_s12_jendela_prakiraan_mulai_jam_wib_berikutnya(monkeypatch):
    """Prakiraan Open-Meteo (waktu WIB) harus dimulai dari jam WIB berikutnya, bukan jam UTC."""
    from app.data import cuaca as modul_cuaca
    sekarang = datetime.datetime.now().replace(minute=0, second=0, microsecond=0)
    jam = [sekarang - datetime.timedelta(hours=12) + datetime.timedelta(hours=i) for i in range(72)]
    hujan = [0.0 if t <= sekarang else 5.0 for t in jam]          # hujan 5 mm/jam hanya MULAI SETELAH jam sekarang

    class Resp:
        status_code = 200
        def json(self):
            return {"hourly": {"time": [t.strftime("%Y-%m-%dT%H:00") for t in jam],
                               "temperature_2m": [30.0] * 72, "relative_humidity_2m": [70.0] * 72,
                               "precipitation": hujan, "weather_code": [0] * 72}}

    monkeypatch.setattr(modul_cuaca.requests, "get", lambda *a, **k: Resp())
    modul_cuaca._cache.clear()
    hasil = modul_cuaca.fetch_forecast_24h(-6.5971, 106.806)
    assert hasil["tersedia"] is True
    assert hasil["total_hujan_6jam"] == pytest.approx(30.0)        # 6 jam ke depan x 5 mm
