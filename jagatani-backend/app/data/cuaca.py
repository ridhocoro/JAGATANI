import datetime
import time
import requests
from typing import Dict, Any, List, Tuple

OPEN_METEO_URL = "https://api.open-meteo.com/v1/forecast"
from app.zona import DEFAULT_LAT, DEFAULT_LNG

CACHE_DETIK = 600   # satu panggilan Open-Meteo per lokasi per 10 menit
_cache: Dict[Tuple[float, float], Tuple[float, Dict[str, Any]]] = {}


def fetch_forecast_24h(lat: float = DEFAULT_LAT, lng: float = DEFAULT_LNG) -> Dict[str, Any]:
    """
    Prakiraan cuaca per jam 24 jam ke depan dari Open-Meteo (data jam setelah jam sekarang).
    total_hujan_6jam = jumlah hujan jam t+1..t+6, total_hujan_24jam = jam t+1..t+24.
    Definisi ini sama dengan kolom prakiraan_hujan_6j dan prakiraan_hujan_24j pada data latih.

    Bila Open-Meteo tidak terjangkau, status = "tidak_tersedia" dan curah hujan diisi 0.
    Angka 0 itu BUKAN prakiraan; pemanggil wajib memeriksa field "tersedia".
    """
    kunci = (round(lat, 3), round(lng, 3))
    sekarang = time.time()
    if kunci in _cache and sekarang - _cache[kunci][0] < CACHE_DETIK:
        return _cache[kunci][1]

    params = {
        "latitude": lat,
        "longitude": lng,
        "hourly": "temperature_2m,relative_humidity_2m,precipitation,weather_code",
        "timezone": "Asia/Jakarta",
        "forecast_days": 2,
    }
    try:
        response = requests.get(OPEN_METEO_URL, params=params, timeout=6)
        if response.status_code == 200:
            hourly = response.json().get("hourly", {})
            times: List[str] = hourly.get("time", [])
            temps = hourly.get("temperature_2m", [])
            hums = hourly.get("relative_humidity_2m", [])
            precips = hourly.get("precipitation", [])
            codes = hourly.get("weather_code", [])

            jam_ini = datetime.datetime.now().strftime("%Y-%m-%dT%H:00")
            mulai = next((i for i, t in enumerate(times) if t > jam_ini), None)
            if mulai is not None and mulai + 24 <= len(times):
                prakiraan = [{
                    "jam_ke": k + 1,
                    "waktu": times[mulai + k],
                    "suhu": float(temps[mulai + k] or 0.0),
                    "kelembaban_udara": float(hums[mulai + k] or 0.0),
                    "curah_hujan": float(precips[mulai + k] or 0.0),
                    "weather_code": int(codes[mulai + k] or 0),
                } for k in range(24)]
                hujan = [p["curah_hujan"] for p in prakiraan]
                hasil = {
                    "status": "online",
                    "tersedia": True,
                    "sumber": "Open-Meteo",
                    "total_hujan_6jam": round(sum(hujan[:6]), 2),
                    "total_hujan_24jam": round(sum(hujan[:24]), 2),
                    "akan_hujan_6jam": sum(hujan[:6]) >= 1.0,
                    "hujan_lebat_24jam": sum(hujan[:24]) >= 20.0,
                    "prakiraan_per_jam": prakiraan,
                }
                _cache[kunci] = (sekarang, hasil)
                return hasil
    except Exception:
        pass

    return get_fallback_forecast()


def get_fallback_forecast() -> Dict[str, Any]:
    """Open-Meteo tidak terjangkau. Tidak ada prakiraan yang dikarang: semua hujan 0 dan tersedia=False."""
    return {
        "status": "tidak_tersedia",
        "tersedia": False,
        "sumber": "Open-Meteo",
        "total_hujan_6jam": 0.0,
        "total_hujan_24jam": 0.0,
        "akan_hujan_6jam": False,
        "hujan_lebat_24jam": False,
        "prakiraan_per_jam": [],
    }
