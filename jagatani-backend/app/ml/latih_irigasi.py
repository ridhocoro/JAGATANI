"""
Pelatihan F-02 (keputusan irigasi) yang jujur.

Perubahan dibanding versi sebelumnya:
1. Tanpa kebocoran: fitur 'forecast_rain_6h' dihapus. Versi lama membuatnya dari
   curah hujan AKTUAL masa depan, sehingga saat inferensi nilainya tidak setara.
   Aturan hujan tetap dijaga oleh pengaman (pengaman.py, syarat #5).
2. Label (ground truth) boleh memakai masa depan, tetapi fitur tidak.
3. Pemilihan model hanya dengan validasi silang deret waktu pada 85% awal data.
   Test set (15% akhir) dievaluasi SEKALI di akhir.
4. Lipatan tanpa kejadian 'perlu' dibuang dari rata-rata, karena recall tidak terdefinisi.
5. Data simulasi: hasil ini bukan bukti performa di lapangan.
"""
import os
import json
import joblib
import numpy as np
import pandas as pd
from sklearn.linear_model import LogisticRegression
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import precision_score, recall_score, f1_score, average_precision_score
from sklearn.model_selection import TimeSeriesSplit

from app.data.preprocess import clean_sensor_data

MODEL_DIR = os.path.join(os.path.dirname(__file__), "model")
MODEL_PATH = os.path.join(MODEL_DIR, "model_irigasi_f02.joblib")
METRICS_PATH = os.path.join(MODEL_DIR, "metrics_f02.json")

# Urutan fitur HARUS sama dengan inferensi di app/api/irigasi.py
FEATURE_COLUMNS_F02 = [
    "kelembaban_tanah",
    "soil_h_lag3",
    "soil_h_roll6",
    "soil_h_diff3",
    "suhu_udara",
    "kelembaban_udara",
    "hujan",
    "hour_sin",
    "hour_cos",
]


def bangun_fitur_f02(df_clean: pd.DataFrame) -> pd.DataFrame:
    rows = []
    for _, g in df_clean.sort_values(["zona_id", "timestamp"]).groupby("zona_id"):
        g = g.copy()
        s = g["kelembaban_tanah"]
        g["soil_h_lag3"] = s.shift(3)
        g["soil_h_roll6"] = s.rolling(6, min_periods=1).mean()
        g["soil_h_diff3"] = s - g["soil_h_lag3"]
        hr = pd.to_datetime(g["timestamp"]).dt.hour
        g["hour_sin"] = np.sin(2 * np.pi * hr / 24.0)
        g["hour_cos"] = np.cos(2 * np.pi * hr / 24.0)
        g["hujan"] = (g["hujan"] > 0).astype(int)

        # Ground truth: kelembaban <30% atau turun <29.5% dalam 6 jam, DAN tidak hujan >=1 mm dalam 6 jam
        fut_min = pd.concat([s.shift(-h) for h in range(1, 7)], axis=1).min(axis=1)
        fut_rain = g["curah_hujan"].iloc[::-1].rolling(6, min_periods=1).sum().iloc[::-1].shift(-1).fillna(0.0)
        g["target_irigasi"] = (((s < 30.0) | (fut_min < 29.5)) & (fut_rain < 1.0)).astype(int)
        rows.append(g)
    out = pd.concat(rows, ignore_index=True).dropna(subset=["soil_h_lag3", "target_irigasi"])
    return out.sort_values("timestamp").reset_index(drop=True)


def _metrik(y_true, y_pred, proba=None):
    m = {
        "precision": float(precision_score(y_true, y_pred, zero_division=0)),
        "recall": float(recall_score(y_true, y_pred, zero_division=0)),
        "f1": float(f1_score(y_true, y_pred, zero_division=0)),
    }
    if proba is not None and np.sum(y_true) > 0:
        m["pr_auc"] = float(average_precision_score(y_true, proba))
    return m


def _kandidat():
    return {
        "logistic_regression": lambda: LogisticRegression(class_weight="balanced", max_iter=2000),
        "random_forest_d4": lambda: RandomForestClassifier(
            n_estimators=200, max_depth=4, min_samples_leaf=5,
            class_weight="balanced_subsample", random_state=42, n_jobs=-1),
        "random_forest_d6": lambda: RandomForestClassifier(
            n_estimators=200, max_depth=6, min_samples_leaf=5,
            class_weight="balanced_subsample", random_state=42, n_jobs=-1),
    }


def train_f02_models():
    os.makedirs(MODEL_DIR, exist_ok=True)
    df_clean, stats = clean_sensor_data()
    d = bangun_fitur_f02(df_clean)

    X = d[FEATURE_COLUMNS_F02].values
    y = d["target_irigasi"].values
    n = len(d)
    cut = int(n * 0.85)
    X_dev, y_dev = X[:cut], y[:cut]
    X_test, y_test = X[cut:], y[cut:]

    # 1. Validasi silang deret waktu pada data pengembangan (85% awal)
    skor = {nama: [] for nama in _kandidat()}
    lipatan_dipakai = 0
    for tr, va in TimeSeriesSplit(n_splits=5).split(X_dev):
        if y_dev[va].sum() == 0:
            continue  # tidak ada kejadian 'perlu' di lipatan ini: recall tidak bermakna
        lipatan_dipakai += 1
        for nama, buat in _kandidat().items():
            model = buat().fit(X_dev[tr], y_dev[tr])
            proba = model.predict_proba(X_dev[va])[:, 1]
            pred = (proba >= 0.5).astype(int)
            skor[nama].append(_metrik(y_dev[va], pred, proba))

    ringkas_cv = {}
    for nama, daftar in skor.items():
        ringkas_cv[nama] = {
            m: {"rata": round(float(np.mean([r[m] for r in daftar])), 3),
                "simpang_baku": round(float(np.std([r[m] for r in daftar])), 3)}
            for m in ["precision", "recall", "f1", "pr_auc"]
        }

    # Model terpilih: PR-AUC rata-rata tertinggi (tidak bergantung pada ambang 0.5)
    terpilih = max(ringkas_cv, key=lambda k: ringkas_cv[k]["pr_auc"]["rata"])

    # 2. Latih ulang pada seluruh data pengembangan, evaluasi test SEKALI
    model_final = _kandidat()[terpilih]().fit(X_dev, y_dev)
    proba_test = model_final.predict_proba(X_test)[:, 1]
    pred_test = (proba_test >= 0.5).astype(int)
    metrik_test = _metrik(y_test, pred_test, proba_test)
    metrik_test["jumlah_positif"] = int(y_test.sum())
    metrik_test["jumlah_sampel"] = int(len(y_test))

    # Baseline aturan: kelembaban saat ini < 30% (tanpa masa depan)
    pred_base = (X_test[:, 0] < 30.0).astype(int)
    baseline_test = _metrik(y_test, pred_base)

    joblib.dump(model_final, MODEL_PATH)

    ringkasan = {
        "fitur_id": "F-02",
        "nama_fitur": "Klasifikasi keputusan irigasi (perlu / tidak perlu)",
        "tanggal_latih": str(pd.Timestamp.now()),
        "jenis_data": "SIMULASI (generator.py), 3 zona x 60 hari; bukan data lapangan",
        "catatan_jujur": (
            "Jumlah kejadian 'perlu' sangat sedikit, sehingga metrik sangat bervariasi. "
            "Fitur hujan masa depan tidak dipakai agar tidak ada kebocoran."
        ),
        "fitur": FEATURE_COLUMNS_F02,
        "jumlah_sampel": {"total": int(n), "pengembangan": int(cut), "test": int(n - cut),
                          "positif_total": int(y.sum())},
        "validasi_silang_deret_waktu": {
            "jumlah_lipatan_dipakai": lipatan_dipakai,
            "hasil": ringkas_cv,
        },
        "model_terpilih": terpilih,
        "test_sekali": {"model": metrik_test},
        "baseline_aturan_ambang_test": baseline_test,
        "alasan_pemilihan": (
            f"{terpilih} dipilih karena PR-AUC rata-rata tertinggi pada validasi silang deret waktu. "
            "Test set hanya dipakai sekali untuk laporan akhir."
        ),
        "top_fitur_explainability": {},
    }
    if hasattr(model_final, "feature_importances_"):
        imp = dict(zip(FEATURE_COLUMNS_F02, model_final.feature_importances_))
        ringkasan["top_fitur_explainability"] = {
            k: round(float(v), 4) for k, v in sorted(imp.items(), key=lambda x: -x[1])[:5]}

    with open(METRICS_PATH, "w") as f:
        json.dump(ringkasan, f, indent=2, ensure_ascii=False)

    print(json.dumps(ringkasan, indent=2, ensure_ascii=False))
    return model_final, ringkasan


if __name__ == "__main__":
    train_f02_models()