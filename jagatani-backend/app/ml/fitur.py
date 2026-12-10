"""
Fitur (X) dan target (y) untuk model F-01 dan F-02.

Aturan utama: fitur untuk LATIH dan fitur untuk PREDIKSI LANGSUNG dihitung oleh fungsi yang sama
(tambah_fitur). Dengan begitu input model di app persis sama dengan input saat model dilatih.

Kolom data mentah yang dibutuhkan (per jam, per zona):
    timestamp, zona_id, kelembaban_tanah, suhu_udara, kelembaban_udara, curah_hujan,
    prakiraan_hujan_6j, prakiraan_hujan_24j
Kolom lain di data sensor (ph_tanah, suhu_tanah, intensitas_cahaya, status_pompa) TIDAK dipakai model F-01
dan F-02. ph_tanah dipakai oleh F-03 (sistem pakar pemupukan), bukan oleh model ML.
"""
from typing import Dict, List, Tuple

import numpy as np
import pandas as pd

from app.zona import ambang_zona

HORIZON_JAM = 24          # F-01 memprediksi 1..24 jam ke depan
HORIZON_LABEL_JAM = 6     # F-02: apakah tanah jatuh di bawah ambang dalam 6 jam ke depan
HUJAN_CUKUP_MM = 1.0      # hujan nyata >= 1 mm dalam 6 jam dianggap cukup, tidak perlu siram
RIWAYAT_MINIMAL_JAM = 6   # kurang dari ini, prediksi langsung ditolak (data belum cukup)
RIWAYAT_IDEAL_JAM = 25    # t, t-1, ..., t-24

# Urutan kolom X. Urutan ini dipakai saat latih dan saat prediksi.
FEATURE_COLUMNS: List[str] = [
    "kelembaban_tanah",      # kelembaban tanah saat ini (%), sensor tanah
    "soil_lag1",             # kelembaban tanah 1 jam lalu
    "soil_lag3",
    "soil_lag6",
    "soil_lag12",
    "soil_lag24",
    "soil_roll6",            # rata-rata 6 jam terakhir
    "soil_roll24",           # rata-rata 24 jam terakhir
    "soil_diff3",            # perubahan 3 jam terakhir (kecepatan mengering)
    "suhu_udara",            # sensor suhu udara (C)
    "kelembaban_udara",      # sensor kelembaban udara (%)
    "hujan_sekarang",        # 1 bila sensor hujan mendeteksi hujan jam ini
    "hujan_3j",              # total hujan terukur 3 jam terakhir (mm)
    "prakiraan_hujan_6j",    # prakiraan Open-Meteo 6 jam ke depan (mm)
    "prakiraan_hujan_24j",   # prakiraan Open-Meteo 24 jam ke depan (mm)
    "hour_sin",              # jam dalam sehari (siklus siang-malam)
    "hour_cos",
    "ambang_siram",          # ambang kelembaban tanaman di zona (cabai 45, tomat 50, sayuran daun 55)
    "selisih_ambang",        # kelembaban_tanah - ambang_siram
]

# Penjelasan tiap fitur, dipakai untuk dokumentasi dan respons API.
# F-02 TIDAK memakai prakiraan hujan sebagai fitur: di data simulasi prakiraan dibuat dari hujan masa depan
# (yang juga menentukan label), sehingga menaikkan skor secara tidak jujur. Hujan ditangani oleh aturan eksplisit
# di inferensi (prakiraan >= 1 mm dalam 6 jam -> tunda siram). F-01 tetap memakainya (lihat ablasi di metrics_f01.json).
FEATURE_COLUMNS_F02 = [c for c in FEATURE_COLUMNS if not c.startswith("prakiraan_hujan")]
INDEKS_F02 = [FEATURE_COLUMNS.index(c) for c in FEATURE_COLUMNS_F02]

KETERANGAN_FITUR: Dict[str, str] = {
    "kelembaban_tanah": "Kelembaban tanah saat ini (sensor tanah, %)",
    "soil_lag1": "Kelembaban tanah 1 jam lalu",
    "soil_lag3": "Kelembaban tanah 3 jam lalu",
    "soil_lag6": "Kelembaban tanah 6 jam lalu",
    "soil_lag12": "Kelembaban tanah 12 jam lalu",
    "soil_lag24": "Kelembaban tanah 24 jam lalu",
    "soil_roll6": "Rata-rata kelembaban tanah 6 jam terakhir",
    "soil_roll24": "Rata-rata kelembaban tanah 24 jam terakhir",
    "soil_diff3": "Perubahan kelembaban tanah dalam 3 jam terakhir",
    "suhu_udara": "Suhu udara saat ini (C)",
    "kelembaban_udara": "Kelembaban udara saat ini (%)",
    "hujan_sekarang": "Sensor hujan: 1 bila sedang hujan",
    "hujan_3j": "Hujan terukur 3 jam terakhir (mm)",
    "prakiraan_hujan_6j": "Prakiraan hujan 6 jam ke depan (Open-Meteo, mm)",
    "prakiraan_hujan_24j": "Prakiraan hujan 24 jam ke depan (Open-Meteo, mm)",
    "hour_sin": "Jam dalam sehari (sin)",
    "hour_cos": "Jam dalam sehari (cos)",
    "ambang_siram": "Ambang siram tanaman di zona (%)",
    "selisih_ambang": "Jarak kelembaban tanah dari ambang (%)",
}

TARGET_F01 = [f"target_h{h}" for h in range(1, HORIZON_JAM + 1)]
TARGET_F02 = "target_irigasi"


def tambah_fitur(df: pd.DataFrame) -> pd.DataFrame:
    """
    Menambahkan kolom FEATURE_COLUMNS ke data per jam. Dihitung per zona, urut waktu.
    Input harus punya 1 baris per jam per zona tanpa lubang waktu.
    Baris awal tiap zona (24 jam pertama) punya lag NaN; pemanggil yang memutuskan membuangnya.
    """
    potongan = []
    for zona, grup in df.sort_values(["zona_id", "timestamp"]).groupby("zona_id"):
        g = grup.copy().reset_index(drop=True)
        soil = g["kelembaban_tanah"]

        g["soil_lag1"] = soil.shift(1)
        g["soil_lag3"] = soil.shift(3)
        g["soil_lag6"] = soil.shift(6)
        g["soil_lag12"] = soil.shift(12)
        g["soil_lag24"] = soil.shift(24)
        g["soil_roll6"] = soil.rolling(6, min_periods=1).mean()
        g["soil_roll24"] = soil.rolling(24, min_periods=1).mean()
        g["soil_diff3"] = soil - g["soil_lag3"]

        g["hujan_sekarang"] = (g["curah_hujan"] > 0).astype(int)
        g["hujan_3j"] = g["curah_hujan"].rolling(3, min_periods=1).sum()

        jam = pd.to_datetime(g["timestamp"]).dt.hour
        g["hour_sin"] = np.sin(2 * np.pi * jam / 24.0)
        g["hour_cos"] = np.cos(2 * np.pi * jam / 24.0)

        ambang = ambang_zona(str(zona))
        g["ambang_siram"] = ambang
        g["selisih_ambang"] = soil - ambang
        potongan.append(g)
    return pd.concat(potongan, ignore_index=True)


def tambah_target(df: pd.DataFrame) -> pd.DataFrame:
    """
    Menambahkan target:
    - target_h1..target_h24: kelembaban tanah 1..24 jam ke depan (y untuk F-01)
    - target_irigasi: 1 bila kelembaban tanah turun di bawah ambang tanaman dalam 6 jam ke depan
      DAN hujan nyata 6 jam ke depan < 1 mm (y untuk F-02)
    Target memakai nilai masa depan yang sebenarnya terjadi, jadi hanya ada di data latih, tidak di prediksi langsung.
    """
    potongan = []
    for zona, grup in df.sort_values(["zona_id", "timestamp"]).groupby("zona_id"):
        g = grup.copy().reset_index(drop=True)
        soil = g["kelembaban_tanah"]
        for h in range(1, HORIZON_JAM + 1):
            g[f"target_h{h}"] = soil.shift(-h)

        terendah = pd.concat([soil] + [soil.shift(-h) for h in range(1, HORIZON_LABEL_JAM + 1)], axis=1).min(axis=1)
        hujan_nyata = g["curah_hujan"][::-1].rolling(HORIZON_LABEL_JAM, min_periods=HORIZON_LABEL_JAM).sum()[::-1].shift(-1)
        ambang = ambang_zona(str(zona))
        label = ((terendah < ambang) & (hujan_nyata < HUJAN_CUKUP_MM)).astype("float")
        label[hujan_nyata.isna()] = np.nan   # ujung data: hujan 6 jam ke depan belum diketahui
        g[TARGET_F02] = label
        potongan.append(g)
    return pd.concat(potongan, ignore_index=True)


def siapkan_matriks_latih(df_bersih: pd.DataFrame) -> pd.DataFrame:
    """Fitur + target, lalu buang baris tepi (24 jam awal dan 24 jam akhir tiap zona)."""
    hasil = tambah_target(tambah_fitur(df_bersih))
    sebelum = len(hasil)
    hasil = hasil.dropna(subset=FEATURE_COLUMNS + TARGET_F01 + [TARGET_F02]).reset_index(drop=True)
    print(f"[Fitur] {sebelum} baris bersih -> {len(hasil)} baris siap latih ({sebelum - len(hasil)} baris tepi dibuang).")
    return hasil


def bangun_fitur_langsung(riwayat_jam: pd.DataFrame) -> Tuple[np.ndarray, Dict[str, object]]:
    """
    Menyusun satu baris X dari riwayat per jam (urut waktu, baris terakhir = sekarang) dengan fungsi
    tambah_fitur yang sama dengan saat latih.

    riwayat_jam wajib punya kolom: timestamp, zona_id, kelembaban_tanah, suhu_udara, kelembaban_udara,
    curah_hujan, prakiraan_hujan_6j, prakiraan_hujan_24j.

    Bila riwayat kurang dari 25 jam, bagian awal diisi dengan nilai tertua yang ada. Ini diberi tanda di info
    ('riwayat_dipadding') supaya pemanggil bisa menampilkan peringatan. Kurang dari RIWAYAT_MINIMAL_JAM jam
    ditolak oleh pemanggil sebelum fungsi ini dipanggil.
    """
    r = riwayat_jam.sort_values("timestamp").reset_index(drop=True).copy()
    jumlah_asli = len(r)
    dipadding = jumlah_asli < RIWAYAT_IDEAL_JAM
    if dipadding:
        kurang = RIWAYAT_IDEAL_JAM - jumlah_asli
        pertama = r.iloc[[0]]
        r = pd.concat([pertama.copy() for _ in range(kurang)] + [r], ignore_index=True)
    else:
        r = r.iloc[-RIWAYAT_IDEAL_JAM:].reset_index(drop=True)

    fitur = tambah_fitur(r)
    baris = fitur.iloc[[-1]][FEATURE_COLUMNS]
    info = {
        "jam_riwayat_asli": int(jumlah_asli),
        "riwayat_dipadding": bool(dipadding),
        "fitur": {k: round(float(baris.iloc[0][k]), 3) for k in FEATURE_COLUMNS},
    }
    return baris.to_numpy(dtype=float), info
