"""
Latih F-02: klasifikasi "perlu siram" (Random Forest Classifier).

X : FEATURE_COLUMNS (sama dengan F-01)
y : target_irigasi = 1 bila kelembaban tanah turun di bawah ambang tanaman dalam 6 jam ke depan
    DAN hujan nyata 6 jam ke depan < 1 mm; selain itu 0.
Ambang keputusan skor = 0.5 (standar). Data validasi hanya untuk memeriksa kewajaran; data UJI dinilai sekali.
Pembanding: aturan ambang sederhana (kelembaban sekarang < ambang) dan Logistic Regression.
"""
import json
import os

import joblib
import numpy as np
import pandas as pd
from sklearn.ensemble import RandomForestClassifier
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import confusion_matrix

from app.data.preprocess import clean_sensor_data, split_data_time_based
from app.ml.evaluasi import evaluate_classification
from app.ml.fitur import FEATURE_COLUMNS, KETERANGAN_FITUR, TARGET_F02, siapkan_matriks_latih

MODEL_DIR = os.path.join(os.path.dirname(__file__), "model")
MODEL_PATH = os.path.join(MODEL_DIR, "model_irigasi_f02.joblib")
METRICS_PATH = os.path.join(MODEL_DIR, "metrics_f02.json")

RF_PARAMS = dict(n_estimators=200, max_depth=10, min_samples_leaf=3, class_weight="balanced",
                 random_state=42, n_jobs=-1)
TARGET_RECALL = 0.90
AMBANG_KEPUTUSAN = 0.50         # skor >= ini -> "perlu". Tetap 0.5: validasi hanya berisi sedikit kasus positif, terlalu noisy untuk menyetel ambang.
LEBAR_PITA_TIDAK_YAKIN = 0.15   # skor di [ambang-0.15, ambang) = "tidak yakin": petani diminta cek lahan


def _ringkas(y, pred):
    cm = confusion_matrix(y, pred, labels=[0, 1])
    return {**evaluate_classification(y, pred), "tp": int(cm[1, 1]), "fn": int(cm[1, 0]),
            "tn": int(cm[0, 0]), "fp": int(cm[0, 1])}


def train_f02_models():
    os.makedirs(MODEL_DIR, exist_ok=True)

    df_clean, _ = clean_sensor_data()
    matriks = siapkan_matriks_latih(df_clean)
    train_df, val_df, test_df = split_data_time_based(matriks)

    X_train, y_train = train_df[FEATURE_COLUMNS].values, train_df[TARGET_F02].astype(int).values
    X_val, y_val = val_df[FEATURE_COLUMNS].values, val_df[TARGET_F02].astype(int).values
    X_test, y_test = test_df[FEATURE_COLUMNS].values, test_df[TARGET_F02].astype(int).values

    def distribusi(y):
        return {"total": int(len(y)), "kelas_0_tidak_perlu": int((y == 0).sum()),
                "kelas_1_perlu": int((y == 1).sum()), "persen_kelas_1": round(float((y == 1).mean() * 100), 2)}

    # Pembanding 1: aturan ambang sederhana (tanpa belajar)
    pred_aturan = (test_df["kelembaban_tanah"] < test_df["ambang_siram"]).astype(int).values
    eval_aturan = _ringkas(y_test, pred_aturan)

    # Pembanding 2: Logistic Regression
    lg = LogisticRegression(class_weight="balanced", max_iter=5000).fit(X_train, y_train)
    eval_lg = _ringkas(y_test, lg.predict(X_test))

    # Produksi: Random Forest
    rf = RandomForestClassifier(**RF_PARAMS).fit(X_train, y_train)
    ambang_keputusan = AMBANG_KEPUTUSAN
    eval_rf_val = _ringkas(y_val, (rf.predict_proba(X_val)[:, 1] >= ambang_keputusan).astype(int))
    skor_test = rf.predict_proba(X_test)[:, 1]
    pred_rf = (skor_test >= ambang_keputusan).astype(int)
    eval_rf = _ringkas(y_test, pred_rf)

    # Pita "tidak yakin"
    batas_bawah = max(0.0, ambang_keputusan - LEBAR_PITA_TIDAK_YAKIN)
    tidak_yakin = (skor_test >= batas_bawah) & (skor_test < ambang_keputusan)

    print(f"[F-02] Aturan ambang   : {eval_aturan}")
    print(f"[F-02] Logistic Reg.   : {eval_lg}")
    print(f"[F-02] Random Forest   : {eval_rf} (ambang skor {ambang_keputusan})")

    pentingnya = sorted(zip(FEATURE_COLUMNS, rf.feature_importances_), key=lambda x: -x[1])
    joblib.dump(rf, MODEL_PATH, compress=3)

    idx = int(np.argmax(skor_test))   # contoh kasus perlu siram dengan skor tertinggi
    baris = test_df.iloc[idx]
    contoh = {
        "zona_id": str(baris["zona_id"]),
        "timestamp": str(baris["timestamp"]),
        "X_masukan": {k: round(float(baris[k]), 3) for k in FEATURE_COLUMNS},
        "y_aktual": int(baris[TARGET_F02]),
        "skor_perlu_siram": round(float(skor_test[idx]), 3),
        "keputusan": "perlu" if skor_test[idx] >= ambang_keputusan else "tidak_perlu",
    }

    metrics = {
        "fitur_id": "F-02",
        "nama_fitur": "Klasifikasi keputusan irigasi (perlu / tidak perlu)",
        "tanggal_latih": str(pd.Timestamp.now()),
        "model_terpilih": "random_forest_classifier",
        "jenis_data": "sintetis (generator, bukan pengukuran lapangan)",
        "x_fitur": [{"nama": k, "keterangan": KETERANGAN_FITUR[k]} for k in FEATURE_COLUMNS],
        "y_target": ("1 = kelembaban tanah turun di bawah ambang tanaman dalam 6 jam ke depan DAN hujan nyata 6 jam ke depan < 1 mm; "
                     "0 = selain itu"),
        "hyperparameter_rf": RF_PARAMS,
        "ambang_keputusan_skor": ambang_keputusan,
        "ambang_tidak_yakin_bawah": round(batas_bawah, 2),
        "cara_memilih_ambang": "Tetap 0.5. Data validasi hanya berisi sedikit kasus positif sehingga terlalu noisy untuk menyetel ambang; hasil di validasi dilaporkan sebagai pemeriksaan kewajaran.",
        "distribusi_sampel": {"train": distribusi(y_train), "validasi": distribusi(y_val), "test": distribusi(y_test)},
        "perbandingan_model": {
            "baseline_aturan_ambang": eval_aturan,
            "logistic_regression": eval_lg,
            "random_forest_classifier": eval_rf,
            "random_forest_pada_data_validasi": eval_rf_val,
        },
        "persen_uji_tidak_yakin": round(float(tidak_yakin.mean() * 100), 1),
        "alasan_pemilihan": (
            "Random Forest dipakai untuk F-02 (satu keluarga model dengan F-01). Pada data sintetis ini Logistic Regression "
            "memberi F1 yang setara atau sedikit lebih tinggi, karena label dibangkitkan dari dinamika yang hampir linier. "
            "Random Forest tetap dipilih agar model bisa menangkap hubungan non-linier pada data lapangan nanti. "
            "Keputusan ini perlu diuji ulang dengan data sensor nyata."
        ),
        "fitur_terpenting": {k: round(float(v), 4) for k, v in pentingnya[:6]},
        "contoh_masukan_keluaran": contoh,
        "catatan": [
            "Seluruh angka dari data sintetis. Belum divalidasi dengan sensor fisik.",
            "Skor adalah proporsi suara pohon, bukan probabilitas terkalibrasi.",
            "Label dibangun dari aturan ambang tanaman yang diterapkan ke kelembaban masa depan di data simulasi.",
        ],
        "kriteria_produk": {
            "target_recall_perlu": f">= {TARGET_RECALL}",
            "hasil_recall_tercapai": eval_rf["recall"],
            "status_kriteria": "LOLOS" if eval_rf["recall"] >= TARGET_RECALL else "PERLU ITERASI",
        },
    }
    with open(METRICS_PATH, "w") as f:
        json.dump(metrics, f, indent=2, ensure_ascii=False)
    print(f"[F-02] Model dan metrik disimpan di {MODEL_DIR} ({os.path.getsize(MODEL_PATH)/1e6:.1f} MB)")
    return rf, metrics


if __name__ == "__main__":
    train_f02_models()
