import os
import sqlite3
from typing import Any, Dict, Optional

import pandas as pd
from fastapi import APIRouter, Query

from app.ml.inferensi import prediksi_kelembaban

router = APIRouter()

DB_PATH = os.path.join(os.path.dirname(os.path.dirname(__file__)), "data", "jagatani.db")


def get_latest_zone_sensors(zona_id: str, limit_hours: int = 24) -> pd.DataFrame:
    """Baris sensor mentah terbaru zona (urut waktu naik). Dipakai penjadwal dan perintah pompa."""
    if not os.path.exists(DB_PATH):
        return pd.DataFrame()
    conn = sqlite3.connect(DB_PATH)
    try:
        df = pd.read_sql_query(
            "SELECT * FROM sensor_logs WHERE zona_id = ? ORDER BY timestamp DESC LIMIT ?",
            conn, params=(zona_id, limit_hours))
    except Exception:
        return pd.DataFrame()
    finally:
        conn.close()
    return df.sort_values(by="timestamp").reset_index(drop=True) if not df.empty else df


@router.get("/prediksi/kelembaban")
def get_prediksi_kelembaban(
    zona: str = Query("zone_a", description="ID zona lahan (zone_a, zone_b, zone_c)"),
    lat: Optional[float] = Query(None, description="Latitude lahan; kosong = koordinat zona"),
    lng: Optional[float] = Query(None, description="Longitude lahan; kosong = koordinat zona"),
) -> Dict[str, Any]:
    """
    F-01: prediksi kelembaban tanah 1..24 jam ke depan (Random Forest).
    Masukan diambil dari riwayat sensor zona (sensor_logs) dan prakiraan hujan Open-Meteo.
    Status: success | data_belum_cukup | data_usang | model_belum_dilatih.
    """
    return prediksi_kelembaban(zona, lat, lng)


def get_sensor_terakhir(zona_id: str) -> Optional[Dict[str, Any]]:
    """Baris sensor terakhir zona tanpa batas waktu; None jika belum ada. Dipakai perintah.py (pengaman memeriksa umur data)."""
    if not os.path.exists(DB_PATH):
        return None
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    try:
        row = conn.execute(
            "SELECT * FROM sensor_logs WHERE zona_id = ? ORDER BY timestamp DESC LIMIT 1", (zona_id,)
        ).fetchone()
    except sqlite3.OperationalError:
        row = None
    finally:
        conn.close()
    return dict(row) if row else None
