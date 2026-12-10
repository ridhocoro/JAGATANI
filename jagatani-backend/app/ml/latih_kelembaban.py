"""
Latih F-01: prediksi kelembaban tanah 1..24 jam ke depan (Random Forest, multi-output).

X : FEATURE_COLUMNS (19 fitur, lihat app/ml/fitur.py)
y : target_h1 .. target_h24 (kelembaban tanah 1..24 jam ke depan, persen)
Model produksi: Random Forest. Pembanding: persistence (ulang nilai sekarang) dan Linear Regression.
"""
import json
import os

import joblib
import numpy as np
import pandas as pd
from sklearn.linear_model import LinearRegression

from app.data.preprocess import clean_sensor_data, split_data_time_based
from app.ml.evaluasi import evaluate_regression, mae_per_horizon, rmse_per_horizon
from app.ml.fitur import FEATURE_COLUMNS, FEATURE_COLUMNS_F02, KETERANGAN_FITUR, TARGET_F01, siapkan_matriks_latih
from app.ml.model_rf import RandomForestPerubahan

MODEL_DIR = os.path.join(os.path.dirname(__file__), "model")
MODEL_PATH = os.path.join(MODEL_DIR, "model_kelembaban_f01.joblib")
METRICS_PATH = os.path.join(MODEL_DIR, "metrics_f01.json")

RF_PARAMS = dict(n_estimators=150, max_depth=12, min_samples_leaf=5, random_state=42, n_jobs=-1)


def train_f01_models():
    os.makedirs(MODEL_DIR, exist_ok=True)

    df_clean, stats = clean_sensor_data()
    matriks = siapkan_matriks_latih(df_clean)
    train_df, val_df, test_df = split_data_time_based(matriks)

    X_train, y_train = train_df[FEATURE_COLUMNS].values, train_df[TARGET_F01].values
    X_test, y_test = test_df[FEATURE_COLUMNS].values, test_df[TARGET_F01].values

    # Pembanding 1: persistence (kelembaban jam depan dianggap sama dengan sekarang)
    pred_base = np.repeat(X_test[:, [0]], 24, axis=1)
    eval_base = evaluate_regression(y_test, pred_base)

    # Pembanding 2: Linear Regression
    lr = LinearRegression().fit(X_train, y_train)
    pred_lr = lr.predict(X_test)
    eval_lr = evaluate_regression(y_test, pred_lr)

    # Produksi: Random Forest
    rf = RandomForestPerubahan(**RF_PARAMS).fit(X_train, y_train)
    pred_rf = rf.predict(X_test)
    eval_rf = evaluate_regression(y_test, pred_rf)

    print(f"[F-01] Persistence      MAE {eval_base['mae']}  RMSE {eval_base['rmse']}")
    print(f"[F-01] Linear Regression MAE {eval_lr['mae']}  RMSE {eval_lr['rmse']}")
    print(f"[F-01] Random Forest     MAE {eval_rf['mae']}  RMSE {eval_rf['rmse']}")

    rmse_h = rmse_per_horizon(y_test, pred_rf)
    mae_h = mae_per_horizon(y_test, pred_rf)

    # Ablasi: tanpa fitur prakiraan hujan. Di data simulasi prakiraan dibuat dari hujan masa depan, jadi MAE di atas
    # kemungkinan optimis. Angka ini hanya pembanding (model produksi tetap memakai prakiraan, karena di lapangan
    # prakiraan Open-Meteo asli membawa informasi).
    idx_tanpa = [FEATURE_COLUMNS.index(c) for c in FEATURE_COLUMNS_F02]
    rf_tanpa = RandomForestPerubahan(**RF_PARAMS).fit(X_train[:, idx_tanpa], y_train)
    pred_tanpa = rf_tanpa.predict(X_test[:, idx_tanpa])
    eval_tanpa = evaluate_regression(y_test, pred_tanpa)
    mae_h_tanpa = mae_per_horizon(y_test, pred_tanpa)
    print(f"[F-01] RF tanpa prakiraan hujan  MAE {eval_tanpa['mae']}  RMSE {eval_tanpa['rmse']}")

    # Contoh nyata: satu baris data uji -> X yang dimasukkan -> y aktual vs prediksi
    idx = int(len(test_df) // 2)
    baris = test_df.iloc[idx]
    contoh = {
        "zona_id": str(baris["zona_id"]),
        "timestamp": str(baris["timestamp"]),
        "X_masukan": {k: round(float(baris[k]), 3) for k in FEATURE_COLUMNS},
        "y_aktual": {f"jam_{h}": round(float(baris[f"target_h{h}"]), 2) for h in (1, 6, 12, 24)},
        "y_prediksi": {f"jam_{h}": round(float(pred_rf[idx, h - 1]), 2) for h in (1, 6, 12, 24)},
    }

    pentingnya = sorted(zip(FEATURE_COLUMNS, rf.feature_importances_), key=lambda x: -x[1])
    joblib.dump(rf, MODEL_PATH, compress=3)

    metrics = {
        "fitur_id": "F-01",
        "nama_fitur": "Prediksi kelembaban tanah 24 jam ke depan",
        "tanggal_latih": str(pd.Timestamp.now()),
        "model_terpilih": "random_forest_regressor",
        "jenis_data": "sintetis (generator, bukan pengukuran lapangan)",
        "jumlah_sampel_latih": int(len(train_df)),
        "jumlah_sampel_validasi": int(len(val_df)),
        "jumlah_sampel_uji": int(len(test_df)),
        "x_fitur": [{"nama": k, "keterangan": KETERANGAN_FITUR[k]} for k in FEATURE_COLUMNS],
        "y_target": "kelembaban tanah (%) pada jam t+1 sampai t+24 (24 keluaran). Model mempelajari perubahannya dari kelembaban sekarang.",
        "hyperparameter_rf": RF_PARAMS,
        "perbandingan_model": {
            "baseline_persistence": eval_base,
            "linear_regression": eval_lr,
            "random_forest_regressor": eval_rf,
        },
        "alasan_pemilihan": (
            "Random Forest dipakai sebagai model produksi (satu keluarga model dengan F-02). Pada data uji, MAE Random Forest "
            f"{eval_rf['mae']} lebih rendah dari Linear Regression {eval_lr['mae']} dan persistence {eval_base['mae']}."
        ),
        "ablasi_tanpa_prakiraan": {
            "mae": eval_tanpa["mae"], "rmse": eval_tanpa["rmse"],
            "mae_per_horizon_jam": mae_h_tanpa,
            "keterangan": ("RF dilatih tanpa prakiraan_hujan_6j/24j. Perkiraan konservatif: prakiraan simulasi bocor dari hujan masa depan, "
                           "sedangkan prakiraan Open-Meteo asli memiliki galat sendiri."),
        },
        "mae_model_terpilih": eval_rf["mae"],
        "rmse_model_terpilih": eval_rf["rmse"],
        "mae_per_horizon_jam": mae_h,
        "rmse_per_horizon_jam": rmse_h,
        "fitur_terpenting": {k: round(float(v), 4) for k, v in pentingnya[:6]},
        "contoh_masukan_keluaran": contoh,
        "catatan": [
            "Seluruh angka dari data sintetis. Belum divalidasi dengan sensor fisik.",
            "Pita ketidakpastian di API memakai RMSE per horizon dari data uji.",
            "MAE model produksi kemungkinan optimis (prakiraan hujan simulasi bocor); lihat ablasi_tanpa_prakiraan.",
        ],
        "kriteria_produk": {
            "target_mae": "<= 5.0 persen poin kelembaban",
            "hasil_mae_tercapai": eval_rf["mae"],
            "status_kriteria": "LOLOS" if eval_rf["mae"] <= 5.0 else "PERLU ITERASI",
        },
    }
    with open(METRICS_PATH, "w") as f:
        json.dump(metrics, f, indent=2, ensure_ascii=False)
    print(f"[F-01] Model dan metrik disimpan di {MODEL_DIR} ({os.path.getsize(MODEL_PATH)/1e6:.1f} MB)")
    return rf, metrics


if __name__ == "__main__":
    train_f01_models()
