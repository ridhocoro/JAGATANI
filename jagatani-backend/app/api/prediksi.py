import os
import json
import joblib
import sqlite3
import datetime
import numpy as np
import pandas as pd
from fastapi import APIRouter, HTTPException, Query
from typing import Optional, Dict, Any

from app.ml.fitur import build_realtime_feature_vector, FEATURE_COLUMNS
from app.data.cuaca import fetch_forecast_24h

router = APIRouter()

BASE_DIR = os.path.dirname(os.path.dirname(__file__))
MODEL_PATH = os.path.join(BASE_DIR, "ml", "model", "model_kelembaban_f01.joblib")
METRICS_PATH = os.path.join(BASE_DIR, "ml", "model", "metrics_f01.json")
DB_PATH = os.path.join(BASE_DIR, "data", "jagatani.db")

_model_f01 = None
_metrics_f01 = None

FORMAT_WAKTU = "%Y-%m-%d %H:%M:%S"


def get_model():
    global _model_f01, _metrics_f01
    if _model_f01 is None and os.path.exists(MODEL_PATH):
        _model_f01 = joblib.load(MODEL_PATH)
    if _metrics_f01 is None and os.path.exists(METRICS_PATH):
        with open(METRICS_PATH, "r") as f:
            _metrics_f01 = json.load(f)
    return _model_f01, _metrics_f01


def get_latest_zone_sensors(zona_id: str, limit_hours: int = 24) -> pd.DataFrame:
    """
    Data sensor zona dalam `limit_hours` jam terakhir, dihitung mundur dari
    timestamp data terbaru zona tersebut (bukan dari jam sekarang). Dengan begitu
    data lama tetap bisa dipakai untuk simulasi. Diurutkan naik berdasarkan waktu.
    """
    if not os.path.exists(DB_PATH):
        return pd.DataFrame()
    conn = sqlite3.connect(DB_PATH)
    try:
        row = conn.execute(
            "SELECT MAX(timestamp) FROM sensor_logs WHERE zona_id = ?", (zona_id,)
        ).fetchone()
        if not row or row[0] is None:
            return pd.DataFrame()
        anchor = datetime.datetime.strptime(row[0], FORMAT_WAKTU)
        cutoff = (anchor - datetime.timedelta(hours=limit_hours)).strftime(FORMAT_WAKTU)
        df = pd.read_sql_query(
            """
            SELECT * FROM sensor_logs
            WHERE zona_id = ? AND timestamp >= ?
            ORDER BY timestamp ASC
            """,
            conn,
            params=(zona_id, cutoff),
        )
    except sqlite3.OperationalError:
        # Tabel belum ada
        return pd.DataFrame()
    finally:
        conn.close()
    return df


def get_sensor_terakhir(zona_id: str) -> Optional[Dict[str, Any]]:
    """Baris sensor terakhir untuk zona, tanpa batas waktu. None jika belum ada data."""
    if not os.path.exists(DB_PATH):
        return None
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    try:
        row = conn.execute(
            "SELECT * FROM sensor_logs WHERE zona_id = ? ORDER BY timestamp DESC LIMIT 1",
            (zona_id,),
        ).fetchone()
    except sqlite3.OperationalError:
        row = None
    finally:
        conn.close()
    return dict(row) if row else None


def ringkas_per_jam(df: pd.DataFrame) -> pd.Series:
    """Rata-rata kelembapan tanah per jam. Jam tanpa data dibuang."""
    if df.empty:
        return pd.Series(dtype=float)
    serie = (
        df.assign(timestamp=pd.to_datetime(df["timestamp"]))
        .set_index("timestamp")["kelembaban_tanah"]
    )
    return serie.resample("1h").mean().dropna()


@router.get("/prediksi/kelembaban")
def get_prediksi_kelembaban(
    zona: str = Query("zone_a", description="ID Zona lahan (misal: zone_a, zone_b, zone_c)"),
    lat: float = Query(-6.5971, description="Latitude lokasi lahan"),
    lng: float = Query(106.8060, description="Longitude lokasi lahan")
) -> Dict[str, Any]:
    """
    F-01: Prediksi kelembaban tanah 24 jam ke depan.
    Timestamp prediksi dihitung runtut dari timestamp log terakhir (t+1 s/d t+24).
    Jika data sensor terakhir sudah lewat > 24 jam dari waktu server, status peringatan data stale disertakan.
    """
    model, metrics = get_model()
    if model is None:
        raise HTTPException(status_code=500, detail="Model F-01 belum dilatih atau tidak ditemukan.")

    df_hist = get_latest_zone_sensors(zona, limit_hours=24)
    hourly = ringkas_per_jam(df_hist)
    if hourly.empty or len(hourly) < 3:
        return {
            "status": "data_belum_cukup",
            "zona_id": zona,
            "pesan": "Sensor belum mengirim cukup data historis untuk zona ini. Minimal dibutuhkan 3 jam log.",
            "prediksi_24_jam": []
        }

    latest_row = df_hist.iloc[-1]
    last_timestamp_str = str(latest_row["timestamp"])
    last_dt = pd.to_datetime(last_timestamp_str)

    # Cek kebaruan data (stale check)
    current_wall_time = pd.Timestamp.now()
    selisih_jam = (current_wall_time - last_dt).total_seconds() / 3600.0
    is_stale = selisih_jam > 24.0

    weather_data = fetch_forecast_24h(lat=lat, lng=lng)
    forecast_rain_6h = weather_data.get("total_hujan_6jam", 0.0)
    forecast_rain_24h = weather_data.get("total_hujan_24jam", 0.0)
    prakiraan_cuaca_jam = weather_data.get("prakiraan_per_jam", [])

    soil_current = float(latest_row["kelembaban_tanah"])
    # Suhu & kelembaban udara diambil dari Open-Meteo (hardware hanya memiliki sensor tanah & hujan)
    if prakiraan_cuaca_jam:
        temp_current = float(prakiraan_cuaca_jam[0].get("suhu", latest_row["suhu_udara"]))
        hum_current = float(prakiraan_cuaca_jam[0].get("kelembaban_udara", latest_row["kelembaban_udara"]))
    else:
        temp_current = float(latest_row["suhu_udara"])
        hum_current = float(latest_row["kelembaban_udara"])
    rain_current = float(latest_row["curah_hujan"]) if "curah_hujan" in latest_row else 0.0

    # Model membutuhkan 24 nilai kelembapan per jam, urut waktu
    history_soil = hourly.tail(24).tolist()
    while len(history_soil) < 24:
        history_soil.insert(0, history_soil[0])

    # Bangun vektor fitur input inferensi
    feat_vec = build_realtime_feature_vector(
        history_24h_soil=history_soil,
        current_temp=temp_current,
        current_hum=hum_current,
        current_rain=rain_current,
        forecast_rain_6h=forecast_rain_6h,
        forecast_rain_24h=forecast_rain_24h,
        timestamp=last_dt
    )

    preds_24h = model.predict(feat_vec)[0]

    # Ambil metrik dari model terpilih
    model_name = metrics.get("model_terpilih", "random_forest_regressor") if metrics else "random_forest_regressor"
    rmse = metrics.get("rmse_model_terpilih", 7.257) if metrics else 7.257
    mae = metrics.get("mae_model_terpilih", 4.521) if metrics else 4.521

    forecast_points = []

    for h in range(1, 25):
        val = float(preds_24h[h - 1])
        val = max(10.0, min(95.0, val))
        lower_bound = max(0.0, round(val - rmse, 2))
        upper_bound = min(100.0, round(val + rmse, 2))

        # Waktu prediksi berlanjut runtut dari timestamp terakhir (t + h)
        waktu_jam = (last_dt + pd.Timedelta(hours=h)).strftime("%Y-%m-%d %H:00")
        hujan_jam = prakiraan_cuaca_jam[h - 1]["curah_hujan"] if (h - 1) < len(prakiraan_cuaca_jam) else 0.0

        forecast_points.append({
            "jam_ke": h,
            "waktu": waktu_jam,
            "prediksi_kelembaban": round(val, 2),
            "batas_bawah": lower_bound,
            "batas_atas": upper_bound,
            "prakiraan_hujan": hujan_jam
        })

    response = {
        "status": "success",
        "fitur_id": "F-01",
        "zona_id": zona,
        "timestamp_terakhir": last_timestamp_str,
        "nilai_aktual_terakhir": soil_current,
        "peringatan_data_stale": is_stale,
        "model_digunakan": model_name,
        "evaluasi_model": {
            "mae": mae,
            "rmse": rmse,
            "satuan": "persen poin kelembaban",
            "keterangan": f"Pita ketidakpastian dihitung berdasarkan rentang ±1 RMSE (±{rmse}%) pada data uji murni."
        },
        "cuaca_open_meteo": {
            "mode": "simulasi_historis_31_oktober" if is_stale else "live_open_meteo",
            "sumber": "simulasi_periode_31_oktober" if is_stale else weather_data.get("status"),
            "keterangan": "Prakiraan cuaca disinkronkan dengan periode data simulasi (31 Oktober 2026)" if is_stale else "Prakiraan cuaca live Open-Meteo",
            "total_hujan_6jam": forecast_rain_6h,
            "total_hujan_24jam": forecast_rain_24h
        },
        "prediksi_24_jam": forecast_points
    }

    if is_stale:
        response["pesan_stale"] = (
            f"Perhatian: Data sensor terakhir berasal dari {last_timestamp_str}. "
            "Prakiraan dihitung melanjutkan titik riwayat terakhir tersebut."
        )

    return response