"""
Generator data sensor SINTETIS (data dummy) untuk melatih dan menguji model JagaTani.

Isi data:
- 3 zona (cabai, tomat, sayuran daun; lihat app/zona.py), 90 hari, 1 baris per jam per zona.
- Cuaca (suhu, kelembaban udara, hujan) dibangkitkan SEKALI per jam dan dipakai bersama oleh semua zona,
  karena ketiga zona berada di lokasi yang sama.
- Kelembaban tanah mengikuti: turun karena evapotranspirasi, naik karena hujan, naik karena penyiraman petani.
- Perilaku petani disengaja "terlambat" (menyiram dengan jeda acak), supaya ada periode tanah kering
  yang bisa dipelajari model. Tanpa itu, tidak ada kasus "perlu siram" untuk dilatih.
- Prakiraan hujan (prakiraan_hujan_6j dan prakiraan_hujan_24j) dibangkitkan dari hujan yang benar-benar
  terjadi di jam-jam berikutnya, lalu diberi galat prakiraan (skala acak, hujan yang terlewat, alarm palsu).
  Kolom ini meniru keluaran Open-Meteo yang tersedia pada waktu t. Hujan nyata ke depan TIDAK dipakai sebagai fitur.

Semua angka di sini sintetis. Bukan hasil pengukuran lapangan.
"""
import datetime
import os
import sqlite3
from typing import Dict

import numpy as np
import pandas as pd

from app.zona import ZONA

DB_PATH = os.path.join(os.path.dirname(__file__), "jagatani.db")
CSV_PATH = os.path.join(os.path.dirname(__file__), "sensor_raw.csv")

KOLOM_SENSOR = [
    "timestamp", "zona_id", "kelembaban_tanah", "ph_tanah", "suhu_udara", "kelembaban_udara",
    "suhu_tanah", "intensitas_cahaya", "curah_hujan", "hujan", "status_pompa",
]
KOLOM_PRAKIRAAN = ["prakiraan_hujan_6j", "prakiraan_hujan_24j"]


def _bangun_cuaca(rng: np.random.Generator, total_jam: int, mulai: datetime.datetime) -> pd.DataFrame:
    """Cuaca per jam untuk satu lokasi (dipakai bersama oleh semua zona)."""
    waktu = [mulai + datetime.timedelta(hours=h) for h in range(total_jam)]
    jam = np.array([t.hour for t in waktu])

    siklus = np.sin((jam - 8) / 24 * 2 * np.pi)
    suhu = 27.0 + 4.5 * siklus + rng.normal(0, 0.5, total_jam)
    lembap = 75.0 - 15.0 * siklus + rng.normal(0, 2.0, total_jam)

    # Intensitas hujan per minggu berbeda (ada minggu kering dan minggu basah)
    minggu = np.arange(total_jam) // (24 * 7)
    faktor_minggu = rng.choice([0.25, 0.6, 1.0, 1.6], size=int(minggu.max()) + 1, p=[0.3, 0.3, 0.25, 0.15])

    hujan = np.zeros(total_jam)
    sisa_jam_hujan = 0
    intensitas = 0.0
    for i in range(total_jam):
        if sisa_jam_hujan == 0:
            peluang_mulai = (0.035 if 13 <= jam[i] <= 18 else 0.012) * faktor_minggu[minggu[i]]
            if rng.random() < peluang_mulai:
                sisa_jam_hujan = int(rng.integers(1, 5))
                intensitas = float(np.clip(rng.gamma(1.6, 3.0), 0.5, 40.0))
        if sisa_jam_hujan > 0:
            hujan[i] = round(max(0.1, intensitas * rng.uniform(0.5, 1.3)), 1)
            sisa_jam_hujan -= 1

    ada_hujan = hujan > 0
    lembap = np.where(ada_hujan, lembap + 15.0, lembap)
    suhu = np.where(ada_hujan, suhu - 2.5, suhu)

    return pd.DataFrame({
        "waktu": waktu,
        "jam": jam,
        "suhu_udara": np.clip(suhu, 22.0, 36.0),
        "kelembaban_udara": np.clip(lembap, 50.0, 98.0),
        "curah_hujan": hujan,
    })


def _bangun_prakiraan(rng: np.random.Generator, hujan: np.ndarray) -> pd.DataFrame:
    """
    Prakiraan hujan 6 jam dan 24 jam ke depan, dilihat dari jam t (jam t sendiri tidak dihitung).
    Dihitung dari hujan yang benar-benar terjadi lalu diberi galat prakiraan:
    - skala galat lognormal,
    - 20% prakiraan untuk hujan yang akan datang meleset jadi 0 (hujan terlewat),
    - 5% alarm palsu kecil saat sebenarnya tidak ada hujan.
    """
    n = len(hujan)
    seri = pd.Series(hujan)
    aktual_6 = seri[::-1].rolling(6, min_periods=1).sum()[::-1].shift(-1).fillna(0.0).to_numpy()
    aktual_24 = seri[::-1].rolling(24, min_periods=1).sum()[::-1].shift(-1).fillna(0.0).to_numpy()

    def beri_galat(aktual: np.ndarray, sigma: float) -> np.ndarray:
        galat = rng.lognormal(mean=0.0, sigma=sigma, size=n)
        hasil = aktual * galat
        terlewat = (aktual > 0) & (rng.random(n) < 0.20)
        hasil = np.where(terlewat, 0.0, hasil)
        palsu = (aktual == 0) & (rng.random(n) < 0.05)
        hasil = np.where(palsu, rng.uniform(0.3, 3.0, n), hasil)
        return np.round(np.maximum(hasil, 0.0), 1)

    return pd.DataFrame({
        "prakiraan_hujan_6j": beri_galat(aktual_6, 0.45),
        "prakiraan_hujan_24j": beri_galat(aktual_24, 0.55),
    })


def _simulasi_zona(rng: np.random.Generator, cuaca: pd.DataFrame, zona_id: str, cfg: Dict) -> pd.DataFrame:
    ambang = cfg["ambang_siram"]
    faktor_et = cfg["faktor_et"]
    total = len(cuaca)

    tanah = float(rng.uniform(ambang + 8, ambang + 22))
    ph = float(rng.uniform(6.0, 6.6))
    pompa_sisa = 0
    baris = []

    for i in range(total):
        c = cuaca.iloc[i]
        jam = int(c["jam"])
        hujan = float(c["curah_hujan"])
        suhu_u = float(c["suhu_udara"])
        lembap_u = float(c["kelembaban_udara"])

        # Evapotranspirasi: lebih besar siang hari dan saat udara kering
        vpd = (100.0 - lembap_u) / 100.0
        siang = 1.0 if 8 <= jam <= 16 else 0.35
        et = (0.12 + 0.75 * vpd * (suhu_u / 30.0)) * faktor_et * siang

        if hujan > 0:
            tanah = min(85.0, tanah + min(14.0, hujan * 1.6))
            pompa_sisa = 0
        elif pompa_sisa > 0:
            tanah = min(80.0, tanah + 7.0)
            pompa_sisa -= 1
        else:
            tanah = max(18.0, tanah - et)
            # Petani menyiram terlambat: baru bertindak setelah tanah melewati ambang dengan jeda acak
            if tanah < ambang - 4.0 and rng.random() < 0.10:
                pompa_sisa = 2

        cahaya = 0.0
        if 6 <= jam <= 18:
            cahaya = max(0.0, 50000 * np.sin((jam - 6) / 12 * np.pi) + rng.normal(0, 2500))
        ph = float(np.clip(ph + rng.normal(0, 0.012), 5.4, 7.2))

        baris.append({
            "timestamp": c["waktu"].strftime("%Y-%m-%d %H:%M:%S"),
            "zona_id": zona_id,
            "kelembaban_tanah": round(float(np.clip(tanah + rng.normal(0, 0.35), 0.0, 100.0)), 2),
            "ph_tanah": round(ph, 2),
            "suhu_udara": round(suhu_u, 2),
            "kelembaban_udara": round(lembap_u, 2),
            "suhu_tanah": round(25.5 + 2.5 * np.sin((jam - 10) / 24 * 2 * np.pi) + rng.normal(0, 0.3), 2),
            "intensitas_cahaya": round(cahaya, 1),
            "curah_hujan": round(hujan, 1),
            "hujan": 1 if hujan > 0 else 0,
            "status_pompa": 1 if (pompa_sisa > 0) else 0,
        })
    return pd.DataFrame(baris)


def generate_synthetic_farm_data(days: int = 90, seed: int = 42) -> pd.DataFrame:
    """
    Menghasilkan data sensor simulasi: days x 24 jam x 3 zona baris, ditambah 5 baris duplikat
    dan 3 nilai anomali (supaya tahap pembersihan data punya pekerjaan nyata).
    """
    rng = np.random.default_rng(seed)
    mulai = datetime.datetime(2026, 9, 1, 0, 0, 0)
    total_jam = days * 24

    cuaca = _bangun_cuaca(rng, total_jam, mulai)
    prakiraan = _bangun_prakiraan(rng, cuaca["curah_hujan"].to_numpy())

    potongan = []
    for zona_id, cfg in ZONA.items():
        df_z = _simulasi_zona(rng, cuaca, zona_id, cfg)
        df_z = pd.concat([df_z, prakiraan], axis=1)
        potongan.append(df_z)
    df = pd.concat(potongan, ignore_index=True)

    # Duplikat (simulasi kirim ulang MQTT) dan anomali sensor (lonjakan listrik / glitch ADC)
    duplikat = df.sample(n=5, random_state=123)
    idx_anomali = df.sample(n=3, random_state=456).index
    df.loc[idx_anomali[0], "kelembaban_tanah"] = 145.0
    df.loc[idx_anomali[1], "ph_tanah"] = 12.8
    df.loc[idx_anomali[2], "suhu_udara"] = 85.0

    df = pd.concat([df, duplikat], ignore_index=True)
    return df.sort_values(by=["zona_id", "timestamp"]).reset_index(drop=True)


def buat_tabel_sensor(conn: sqlite3.Connection) -> None:
    conn.execute("""
        CREATE TABLE IF NOT EXISTS sensor_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp TEXT NOT NULL,
            zona_id TEXT NOT NULL,
            kelembaban_tanah REAL NOT NULL,
            ph_tanah REAL,
            suhu_udara REAL NOT NULL,
            kelembaban_udara REAL NOT NULL,
            suhu_tanah REAL,
            intensitas_cahaya REAL,
            curah_hujan REAL,
            hujan INTEGER,
            status_pompa INTEGER,
            sumber TEXT DEFAULT 'sensor'
        )
    """)


def save_to_db_and_csv(df: pd.DataFrame) -> None:
    """CSV mentah menyimpan semua kolom (termasuk prakiraan). Tabel sensor_logs hanya kolom sensor."""
    df.to_csv(CSV_PATH, index=False)

    conn = sqlite3.connect(DB_PATH)
    conn.execute("DROP TABLE IF EXISTS sensor_logs")
    buat_tabel_sensor(conn)
    df_db = df[KOLOM_SENSOR].copy()
    df_db["sumber"] = "sintetis"
    df_db.to_sql("sensor_logs", conn, if_exists="append", index=False)
    conn.commit()
    conn.close()
    print(f"[Generator] {len(df)} baris -> {CSV_PATH} dan tabel sensor_logs di {DB_PATH}")


if __name__ == "__main__":
    save_to_db_and_csv(generate_synthetic_farm_data(days=90))
