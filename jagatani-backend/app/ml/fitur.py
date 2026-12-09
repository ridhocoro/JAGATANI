import numpy as np
import pandas as pd
from typing import Tuple, List, Dict, Any


FEATURE_COLUMNS = [
    "kelembaban_tanah",
    "soil_h_lag3",
    "soil_h_roll6",
    "soil_h_diff3",
    "suhu_udara",
    "kelembaban_udara",
    "hujan",
    "forecast_rain_6h",
    "hour_sin",
    "hour_cos",
]


def extract_features(df: pd.DataFrame) -> pd.DataFrame:
    """
    Rekayasa Fitur Inti (10 Fitur) untuk F-01 dan F-02:
    - Kelembaban tanah saat ini, lag 3 jam, rolling mean 6 jam, dan selisih 3 jam terakhir
    - Suhu udara, kelembaban udara, status hujan, dan prakiraan curah hujan 6 jam ke depan
    - Siklus diurnal sinus/cosinus jam
    """
    df = df.sort_values(by=["zona_id", "timestamp"]).copy()
    processed_zones = []

    for zone, group in df.groupby("zona_id"):
        g = group.copy()

        # 1. Fitur inti kelembaban tanah
        g["soil_h_lag3"] = g["kelembaban_tanah"].shift(3)
        g["soil_h_roll6"] = g["kelembaban_tanah"].rolling(window=6, min_periods=1).mean()
        g["soil_h_diff3"] = g["kelembaban_tanah"] - g["soil_h_lag3"]

        # 2. Prakiraan Hujan 6 jam ke depan (Fitur Input yang tersedia di waktu t)
        future_rain_actual_6h = g["curah_hujan"].iloc[::-1].rolling(window=6, min_periods=1).sum().iloc[::-1].shift(-6).fillna(0.0)

        np.random.seed(42)
        noise_6h = np.random.normal(0, 0.1, size=len(g))
        g["forecast_rain_6h"] = np.maximum(0.0, future_rain_actual_6h + noise_6h).round(2)

        # 3. Siklus waktu jam (sin & cos)
        timestamps = pd.to_datetime(g["timestamp"])
        hours = timestamps.dt.hour
        g["hour_sin"] = np.sin(2 * np.pi * hours / 24.0)
        g["hour_cos"] = np.cos(2 * np.pi * hours / 24.0)

        # 4. Targets untuk F-01: Horizon 1 sampai 24 jam ke depan
        for h in range(1, 25):
            g[f"target_h{h}"] = g["kelembaban_tanah"].shift(-h)

        # 5. Target Ground Truth untuk F-02: Klasifikasi Keputusan Irigasi
        min_soil_next_6h = g[[f"target_h{h}" for h in range(1, 7)]].min(axis=1)
        perlu_irigasi = (
            ((g["kelembaban_tanah"] < 30.0) | (min_soil_next_6h < 29.5)) &
            (future_rain_actual_6h < 1.0)
        ).astype(int)
        g["target_irigasi"] = perlu_irigasi

        processed_zones.append(g)

    result_df = pd.concat(processed_zones, ignore_index=True)
    result_df = result_df.dropna().reset_index(drop=True)
    print(f"[Fitur] Matriks Fitur Inti Bersih: {len(result_df)} baris ({len(FEATURE_COLUMNS)} fitur).")
    return result_df


def build_realtime_feature_vector(
    history_24h_soil: List[float],
    current_temp: float,
    current_hum: float,
    current_rain: float,
    forecast_rain_6h: float,
    forecast_rain_24h: float = 0.0,
    timestamp: pd.Timestamp = None
) -> np.ndarray:
    if timestamp is None:
        timestamp = pd.Timestamp.now()

    soil_current = history_24h_soil[-1]
    soil_lag3 = history_24h_soil[-4] if len(history_24h_soil) >= 4 else soil_current
    soil_roll6 = float(np.mean(history_24h_soil[-6:])) if len(history_24h_soil) >= 6 else soil_current
    soil_diff3 = soil_current - soil_lag3

    hour = timestamp.hour
    hour_sin = np.sin(2 * np.pi * hour / 24.0)
    hour_cos = np.cos(2 * np.pi * hour / 24.0)

    is_rain = 1 if current_rain > 0 else 0

    features = [
        soil_current,
        soil_lag3,
        soil_roll6,
        soil_diff3,
        current_temp,
        current_hum,
        is_rain,
        forecast_rain_6h,
        hour_sin,
        hour_cos,
    ]
    return np.array([features])
