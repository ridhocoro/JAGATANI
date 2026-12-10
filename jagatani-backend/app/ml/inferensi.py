"""
Layanan inferensi F-01 dan F-02: satu-satunya jalur dari data sensor ke keluaran model.

Dipakai oleh endpoint API (/prediksi/kelembaban, /keputusan/irigasi), penjadwal pompa, dan perintah pompa,
sehingga semuanya memakai model Random Forest yang sama dan fitur yang sama dengan saat latih.

Alur:
    sensor_logs (diisi POST /sensor dari app, listener MQTT, atau replay data simulasi)
      -> riwayat_per_jam(): rata-rata per jam, 1 baris per jam
      -> prakiraan hujan Open-Meteo (fetch_forecast_24h)
      -> bangun_fitur_langsung(): X (fungsi yang sama dengan saat latih)
      -> model.predict / predict_proba
"""
import datetime
import json
import os
import sqlite3
from typing import Any, Dict, Optional

import joblib
import numpy as np
import pandas as pd

from app.data.cuaca import fetch_forecast_24h
from app.ml.fitur import (FEATURE_COLUMNS, FEATURE_COLUMNS_F02, HORIZON_JAM, INDEKS_F02, RIWAYAT_MINIMAL_JAM,
                          bangun_fitur_langsung)
from app.zona import ambang_zona, info_zona

BASE_DIR = os.path.dirname(os.path.dirname(__file__))
DB_PATH = os.path.join(BASE_DIR, "data", "jagatani.db")
MODEL_DIR = os.path.join(BASE_DIR, "ml", "model")

UMUR_DATA_MAKS_MENIT = 180      # data sensor lebih tua dari ini dianggap usang; model tidak dijalankan
SELISIH_KRITIS = 15.0           # tanah >= 15 poin di bawah ambang tanpa prakiraan hujan: perlu siram (aturan pengaman)

_cache: Dict[str, Any] = {}


# --------------------------------------------------------------------------------------
# Model dan metrik
# --------------------------------------------------------------------------------------
_galat: Dict[str, str] = {}     # penyebab gagal muat per model ('f01' / 'f02')
_status_latih = {"sedang_berjalan": False, "terakhir": None}


def muat_model(nama: str):
    """nama: 'f01' atau 'f02'. Mengembalikan (model, metrik); (None, None) bila belum dilatih atau gagal dimuat.
    Penyebab gagal dimuat (mis. beda versi scikit-learn) disimpan di _galat dan tidak membuat server error."""
    if nama not in ("f01", "f02"):
        raise ValueError("nama model harus 'f01' atau 'f02'")
    if nama not in _cache:
        path_model = os.path.join(MODEL_DIR, f"model_{'kelembaban_f01' if nama == 'f01' else 'irigasi_f02'}.joblib")
        path_metrik = os.path.join(MODEL_DIR, f"metrics_{nama}.json")
        if not os.path.exists(path_model):
            _galat[nama] = "file model tidak ditemukan"
            return None, None
        try:
            metrik = json.load(open(path_metrik)) if os.path.exists(path_metrik) else {}
            _cache[nama] = (joblib.load(path_model), metrik)
            _galat.pop(nama, None)
        except Exception as e:   # beda versi scikit-learn/numpy, file rusak, dll.
            _galat[nama] = f"{type(e).__name__}: {str(e)[:200]}"
            return None, None
    return _cache[nama]


def galat_model() -> Dict[str, str]:
    return dict(_galat)


def status_pelatihan() -> Dict[str, Any]:
    return dict(_status_latih)


def latih_ulang_jika_perlu(sinkron: bool = False) -> bool:
    """Jika F-01 atau F-02 gagal dimuat, latih ulang dari data simulasi dengan versi library yang terpasang.
    Berjalan di latar belakang (sinkron=False) supaya server langsung hidup. Mengembalikan True bila pelatihan dimulai."""
    if _status_latih["sedang_berjalan"]:
        return False
    if all(muat_model(n)[0] is not None for n in ("f01", "f02")):
        return False

    def _kerja():
        try:
            from app.ml.latih_kelembaban import train_f01_models
            from app.ml.latih_irigasi import train_f02_models
            train_f01_models()
            train_f02_models()
            segarkan_cache_model()
            _status_latih["terakhir"] = "berhasil"
        except Exception as e:
            _status_latih["terakhir"] = f"gagal: {type(e).__name__}: {str(e)[:200]}"
        finally:
            _status_latih["sedang_berjalan"] = False

    _status_latih["sedang_berjalan"] = True
    if sinkron:
        _kerja()
    else:
        import threading
        threading.Thread(target=_kerja, daemon=True).start()
    return True


def segarkan_cache_model() -> None:
    _cache.clear()


# --------------------------------------------------------------------------------------
# Riwayat sensor
# --------------------------------------------------------------------------------------
def riwayat_per_jam(zona_id: str, jam: int = 30) -> pd.DataFrame:
    """
    Riwayat sensor zona dari sensor_logs, dirata-rata per jam (hujan dijumlahkan), 1 baris per jam.
    Jam yang kosong diisi interpolasi (maks 6 jam berturut-turut). Kolom 'sumber' dan 'umur_menit' berisi
    sumber dan umur pembacaan terakhir. Kosong bila tidak ada data.
    """
    if not os.path.exists(DB_PATH):
        return pd.DataFrame()
    conn = sqlite3.connect(DB_PATH)
    try:
        raw = pd.read_sql_query(
            "SELECT * FROM sensor_logs WHERE zona_id = ? ORDER BY timestamp DESC LIMIT ?",
            conn, params=(zona_id, jam * 70))
    except Exception:
        return pd.DataFrame()
    finally:
        conn.close()
    if raw.empty:
        return pd.DataFrame()

    raw["timestamp"] = pd.to_datetime(raw["timestamp"])
    raw = raw.sort_values("timestamp")
    terakhir = raw.iloc[-1]
    raw["jam"] = raw["timestamp"].dt.floor("h")
    per_jam = raw.groupby("jam").agg(
        kelembaban_tanah=("kelembaban_tanah", "mean"),
        suhu_udara=("suhu_udara", "mean"),
        kelembaban_udara=("kelembaban_udara", "mean"),
        curah_hujan=("curah_hujan", "sum"),
        ph_tanah=("ph_tanah", "mean"),
    )
    per_jam = per_jam.reindex(pd.date_range(per_jam.index.min(), per_jam.index.max(), freq="h"))
    for kol in ("kelembaban_tanah", "suhu_udara", "kelembaban_udara", "ph_tanah"):
        # ph_tanah boleh NULL semua (sensor tanpa pH) -> tipe object; paksa numerik agar interpolasi tidak error
        per_jam[kol] = pd.to_numeric(per_jam[kol], errors="coerce").interpolate(limit=6, limit_direction="both")
    per_jam["curah_hujan"] = per_jam["curah_hujan"].fillna(0.0)
    per_jam = per_jam.dropna(subset=["kelembaban_tanah", "suhu_udara", "kelembaban_udara"]).tail(jam)

    out = per_jam.reset_index().rename(columns={"index": "timestamp"})
    out["zona_id"] = zona_id
    out.attrs["sumber"] = str(terakhir.get("sumber", "sensor"))
    out.attrs["timestamp_terakhir"] = terakhir["timestamp"]
    out.attrs["umur_menit"] = (pd.Timestamp.now() - terakhir["timestamp"]).total_seconds() / 60.0
    return out


def simpan_pembacaan(data: Dict[str, Any]) -> int:
    """Menyimpan satu pembacaan sensor. Dipakai POST /sensor dan listener MQTT."""
    from app.data.ingest import save_sensor_reading
    return save_sensor_reading(data, throttle=False)


# --------------------------------------------------------------------------------------
# Penyiapan masukan (dipakai F-01 dan F-02)
# --------------------------------------------------------------------------------------
def _siapkan_masukan(zona_id: str, lat: Optional[float], lng: Optional[float],
                     override_sensor: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    """
    Mengembalikan dict berisi X siap pakai, atau {'galat': {...}} bila data belum bisa dipakai.
    override_sensor: nilai sensor langsung dari pemanggil (kelembaban_tanah, suhu_udara, kelembaban_udara, hujan_mm);
    dipakai untuk menggantikan baris terakhir riwayat (mis. app mengirim bacaan terbaru bersama permintaan).
    """
    cfg = info_zona(zona_id)
    lat = cfg["lat"] if lat is None else lat
    lng = cfg["lng"] if lng is None else lng

    r = riwayat_per_jam(zona_id)
    if r.empty or len(r) < RIWAYAT_MINIMAL_JAM:
        return {"galat": {
            "status": "data_belum_cukup",
            "pesan": (f"Riwayat sensor zona {zona_id} baru {0 if r.empty else len(r)} jam. "
                      f"Dibutuhkan minimal {RIWAYAT_MINIMAL_JAM} jam data sensor. "
                      "Kirim data lewat POST /sensor atau tunggu gateway Zigbee mengirim data."),
        }}

    umur = float(r.attrs.get("umur_menit", 0.0))
    if umur > UMUR_DATA_MAKS_MENIT:
        return {"galat": {
            "status": "data_usang",
            "pesan": (f"Data sensor terakhir {r.attrs['timestamp_terakhir']} (sudah {umur/60:.1f} jam lalu). "
                      "Sensor atau gateway mungkin mati. Model tidak dijalankan pada data usang; cek lahan langsung."),
        }}

    if override_sensor:
        for kol in ("kelembaban_tanah", "suhu_udara", "kelembaban_udara"):
            if override_sensor.get(kol) is not None:
                r.loc[r.index[-1], kol] = float(override_sensor[kol])
        if override_sensor.get("hujan_mm") is not None:
            r.loc[r.index[-1], "curah_hujan"] = float(override_sensor["hujan_mm"])

    cuaca = fetch_forecast_24h(lat=lat, lng=lng)
    r["prakiraan_hujan_6j"] = float(cuaca["total_hujan_6jam"])
    r["prakiraan_hujan_24j"] = float(cuaca["total_hujan_24jam"])

    X, info = bangun_fitur_langsung(r)
    return {
        "X": X, "info": info, "cuaca": cuaca, "riwayat": r, "umur_menit": umur, "cfg": cfg,
        "sumber_data": r.attrs.get("sumber", "sensor"),
        "timestamp_terakhir": str(r.attrs["timestamp_terakhir"]),
        "peringatan": ([] if info["jam_riwayat_asli"] >= 25 else
                       [f"Riwayat sensor baru {info['jam_riwayat_asli']} jam (ideal 25); bagian awal diisi dengan nilai tertua."])
                      + ([] if cuaca["tersedia"] else ["Prakiraan hujan Open-Meteo tidak tersedia; dihitung tanpa prakiraan."]),
    }


# --------------------------------------------------------------------------------------
# F-01
# --------------------------------------------------------------------------------------
def prediksi_kelembaban(zona_id: str, lat: Optional[float] = None, lng: Optional[float] = None) -> Dict[str, Any]:
    model, metrik = muat_model("f01")
    if model is None:
        return {"status": "model_belum_dilatih", "zona_id": zona_id,
                "pesan": "Model F-01 belum dilatih. Jalankan python -m app.ml.latih_kelembaban.", "prediksi_24_jam": []}

    m = _siapkan_masukan(zona_id, lat, lng)
    if "galat" in m:
        return {"zona_id": zona_id, "prediksi_24_jam": [], **m["galat"]}

    pred = model.predict(m["X"])[0]
    rmse_h = metrik.get("rmse_per_horizon_jam") or [metrik.get("rmse_model_terpilih", 6.0)] * HORIZON_JAM
    mae = metrik.get("mae_model_terpilih")
    rmse = metrik.get("rmse_model_terpilih")
    t_akhir = pd.to_datetime(m["timestamp_terakhir"]).floor("h")
    hujan_jam = m["cuaca"].get("prakiraan_per_jam", [])

    titik = []
    for h in range(1, HORIZON_JAM + 1):
        nilai = float(np.clip(pred[h - 1], 0.0, 100.0))
        titik.append({
            "jam_ke": h,
            "waktu": (t_akhir + pd.Timedelta(hours=h)).strftime("%Y-%m-%d %H:00"),
            "prediksi_kelembaban": round(nilai, 2),
            "batas_bawah": round(max(0.0, nilai - rmse_h[h - 1]), 2),
            "batas_atas": round(min(100.0, nilai + rmse_h[h - 1]), 2),
            "prakiraan_hujan": hujan_jam[h - 1]["curah_hujan"] if h - 1 < len(hujan_jam) else 0.0,
        })

    return {
        "status": "success",
        "fitur_id": "F-01",
        "zona_id": zona_id,
        "tanaman": m["cfg"]["tanaman"],
        "ambang_siram": m["cfg"]["ambang_siram"],
        "timestamp_terakhir": m["timestamp_terakhir"],
        "nilai_aktual_terakhir": round(float(m["riwayat"]["kelembaban_tanah"].iloc[-1]), 2),
        "umur_data_menit": round(m["umur_menit"], 1),
        "sumber_data": m["sumber_data"],
        "peringatan_data_stale": False,
        "peringatan": m["peringatan"],
        "model_digunakan": metrik.get("model_terpilih", "random_forest_regressor"),
        "evaluasi_model": {
            "mae": mae, "rmse": rmse, "satuan": "poin persen kelembaban",
            "mae_tanpa_prakiraan_hujan": (metrik.get("ablasi_tanpa_prakiraan") or {}).get("mae"),
            "keterangan": ("MAE dan RMSE dari data uji simulasi. Prakiraan hujan di data simulasi dibuat dari hujan masa depan, "
                           "jadi MAE kemungkinan optimis; mae_tanpa_prakiraan_hujan adalah perkiraan konservatif. "
                           "Pita ketidakpastian = prediksi ±1 RMSE pada horizon yang sama."),
        },
        "cuaca_open_meteo": {
            "mode": "live" if m["cuaca"]["tersedia"] else "tidak_tersedia",
            "sumber": m["cuaca"]["status"],
            "total_hujan_6jam": m["cuaca"]["total_hujan_6jam"],
            "total_hujan_24jam": m["cuaca"]["total_hujan_24jam"],
        },
        "masukan_model": {"jam_riwayat_asli": m["info"]["jam_riwayat_asli"], "fitur": m["info"]["fitur"]},
        "prediksi_24_jam": titik,
    }


# --------------------------------------------------------------------------------------
# F-02
# --------------------------------------------------------------------------------------
def keputusan_irigasi(zona_id: str, override_sensor: Optional[Dict[str, Any]] = None,
                      lat: Optional[float] = None, lng: Optional[float] = None) -> Dict[str, Any]:
    model, metrik = muat_model("f02")
    if model is None:
        return {"status": "model_belum_dilatih", "zona_id": zona_id, "keputusan": "tidak_tersedia", "confidence": 0.0,
                "alasan": "Model F-02 belum dilatih. Jalankan python -m app.ml.latih_irigasi."}

    m = _siapkan_masukan(zona_id, lat, lng, override_sensor)
    if "galat" in m:
        return {"zona_id": zona_id, "keputusan": "tidak_tersedia", "confidence": 0.0,
                "alasan": m["galat"]["pesan"], "rekomendasi_aksi": "Cek lahan langsung (CEK_MANUAL)", **m["galat"]}

    cfg, cuaca = m["cfg"], m["cuaca"]
    tanah = float(m["info"]["fitur"]["kelembaban_tanah"])
    ambang = float(cfg["ambang_siram"])
    hujan6 = float(cuaca["total_hujan_6jam"])
    th = float(metrik.get("ambang_keputusan_skor", 0.5))
    bawah = float(metrik.get("ambang_tidak_yakin_bawah", max(0.0, th - 0.15)))

    skor = float(model.predict_proba(m["X"][:, INDEKS_F02])[0][1])   # F-02 tanpa fitur prakiraan hujan
    sumber_keputusan = "model_random_forest"

    if not cuaca["tersedia"]:
        keputusan = "tidak_yakin"
        alasan = (f"Kelembaban tanah {tanah:.1f}% (ambang {cfg['tanaman']} {ambang:.0f}%). "
                  "Prakiraan hujan tidak tersedia, jadi sistem tidak memutuskan. Mohon cek lahan langsung.")
        aksi = "Cek lahan langsung (CEK_MANUAL)"
    elif tanah <= ambang - SELISIH_KRITIS and hujan6 < 1.0:
        # Aturan pengaman: kondisi di luar pengalaman model tidak diserahkan ke model
        keputusan, sumber_keputusan = "perlu", "aturan_pengaman"
        skor = max(skor, th)
        alasan = (f"Kelembaban tanah {tanah:.1f}% sudah {ambang - tanah:.0f} poin di bawah ambang {cfg['tanaman']} "
                  f"{ambang:.0f}% dan tidak ada prakiraan hujan ({hujan6:.1f} mm dalam 6 jam).")
        aksi = "Siram sekarang"
    elif skor >= th and hujan6 >= 1.0:
        # Hujan ditangani aturan eksplisit karena model F-02 tidak melihat prakiraan hujan
        keputusan, sumber_keputusan = "tidak_perlu", "aturan_hujan"
        alasan = (f"Kelembaban tanah {tanah:.1f}% (ambang {cfg['tanaman']} {ambang:.0f}%) cenderung turun, tetapi diprakirakan "
                  f"hujan {hujan6:.1f} mm dalam 6 jam. Penyiraman ditunda supaya air tidak terbuang.")
        aksi = "Tunda, pantau hujan"
    elif skor >= th:
        keputusan = "perlu"
        alasan = (f"Kelembaban tanah {tanah:.1f}% (ambang {cfg['tanaman']} {ambang:.0f}%) dan diperkirakan turun di bawah "
                  f"ambang dalam 6 jam ke depan. Prakiraan hujan {hujan6:.1f} mm tidak cukup menahannya.")
        aksi = "Siram sekarang"
    elif skor >= bawah:
        keputusan = "tidak_yakin"
        alasan = (f"Kelembaban tanah {tanah:.1f}% (ambang {cfg['tanaman']} {ambang:.0f}%), kondisinya di perbatasan. "
                  "Model belum cukup yakin. Periksa tanah langsung sebelum menyiram.")
        aksi = "Cek lahan langsung"
    else:
        keputusan = "tidak_perlu"
        if tanah < ambang and hujan6 >= 1.0:
            alasan = (f"Kelembaban tanah {tanah:.1f}% sudah di bawah ambang {ambang:.0f}%, tetapi diprakirakan hujan "
                      f"{hujan6:.1f} mm dalam 6 jam. Penyiraman ditunda supaya air tidak terbuang.")
            aksi = "Tunda, pantau hujan"
        else:
            alasan = (f"Kelembaban tanah {tanah:.1f}% masih di atas ambang {cfg['tanaman']} {ambang:.0f}% "
                      "dan diperkirakan tidak turun di bawah ambang dalam 6 jam.")
            aksi = "Tidak perlu menyiram"

    perlu = keputusan == "perlu"
    skor_tersedia = bool(cuaca["tersedia"])
    confidence = skor if perlu else (1.0 - skor if keputusan == "tidak_perlu" else 1.0 - abs(skor - th) / max(th, 1e-6))
    confidence = round(float(np.clip(confidence, 0.0, 1.0)), 3) if skor_tersedia else 0.0

    return {
        "status": "success",
        "fitur_id": "F-02",
        "zona_id": zona_id,
        "tanaman": cfg["tanaman"],
        "ambang_siram": ambang,
        "keputusan": keputusan,
        "confidence": confidence,
        "status_keyakinan": "rendah" if keputusan == "tidak_yakin" else ("tinggi" if confidence >= 0.75 else "sedang"),
        "alasan": alasan,
        "rekomendasi_aksi": aksi,
        "sumber_keputusan": sumber_keputusan,
        "peringatan": m["peringatan"],
        "sumber_data": m["sumber_data"],
        "timestamp_terakhir": m["timestamp_terakhir"],
        "umur_data_menit": round(m["umur_menit"], 1),
        "probabilitas": {
            "perlu_irigasi": round(skor, 3) if skor_tersedia else None,
            "tidak_perlu_irigasi": round(1.0 - skor, 3) if skor_tersedia else None,
            "catatan": "Skor = proporsi pohon Random Forest yang memilih 'perlu siram'. Bukan probabilitas terkalibrasi.",
        },
        "ambang_skor": {"perlu_jika_skor_minimal": th, "tidak_yakin_jika_skor_minimal": bawah},
        "konteks_sensor": {
            "kelembaban_tanah": tanah,
            "suhu_udara": m["info"]["fitur"]["suhu_udara"],
            "prakiraan_hujan_6jam_mm": hujan6,
        },
        "masukan_model": {
            "jam_riwayat_asli": m["info"]["jam_riwayat_asli"],
            "fitur": {k: m["info"]["fitur"][k] for k in FEATURE_COLUMNS_F02},
            "catatan": "Prakiraan hujan bukan fitur model F-02; dipakai oleh aturan hujan (prakiraan 6 jam >= 1 mm = tunda).",
        },
        "model_info": {
            "nama": metrik.get("model_terpilih", "random_forest_classifier"),
            "fokus_optimasi": "Recall tinggi (jangan sampai tanah kering terlewat)",
            "recall_uji": (metrik.get("perbandingan_model", {}).get("random_forest_classifier", {}) or {}).get("recall"),
            "precision_uji": (metrik.get("perbandingan_model", {}).get("random_forest_classifier", {}) or {}).get("precision"),
        },
    }
