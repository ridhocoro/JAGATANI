"""
Latih F-02: klasifikasi "perlu siram" (Random Forest Classifier).

X : FEATURE_COLUMNS_F02 (17 fitur; TANPA prakiraan hujan, lihat app/ml/fitur.py)
y : target_irigasi = 1 bila kelembaban tanah turun di bawah ambang tanaman dalam 6 jam ke depan
    DAN hujan nyata 6 jam ke depan < 1 mm; selain itu 0.

Alur yang jujur:
  1. Pemilihan konfigurasi Random Forest memakai validasi silang deret waktu pada 85% data awal (train + validasi).
     Data uji (15% akhir) TIDAK dipakai untuk memilih apa pun.
  2. Model akhir dilatih pada 85% data awal, lalu data uji dinilai SEKALI.
  3. Logistic Regression dan aturan ambang hanya pembanding. Random Forest dipakai sebagai model produksi
     karena keputusan produk (satu keluarga model dengan F-01), bukan karena skornya paling tinggi.
  4. Hasil dengan fitur prakiraan hujan ("bocor") dan tanpa fitur ambang dilaporkan sebagai pembanding.
  5. Teks alasan_pemilihan dibuat dari angka hasil, bukan ditulis manual.
"""
import json
import os

import joblib
import numpy as np
import pandas as pd
from sklearn.ensemble import RandomForestClassifier
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import average_precision_score, confusion_matrix, f1_score, precision_score, recall_score
from sklearn.model_selection import TimeSeriesSplit
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler

from app.data.preprocess import clean_sensor_data, split_data_time_based
from app.ml.evaluasi import evaluate_classification
from app.ml.fitur import FEATURE_COLUMNS, FEATURE_COLUMNS_F02, KETERANGAN_FITUR, TARGET_F02, siapkan_matriks_latih

MODEL_DIR = os.path.join(os.path.dirname(__file__), "model")
MODEL_PATH = os.path.join(MODEL_DIR, "model_irigasi_f02.joblib")
METRICS_PATH = os.path.join(MODEL_DIR, "metrics_f02.json")

TARGET_RECALL = 0.90
AMBANG_KEPUTUSAN = 0.50         # skor >= ini -> "perlu". Tetap 0.5: kasus positif di validasi terlalu sedikit untuk menyetel ambang.
LEBAR_PITA_TIDAK_YAKIN = 0.15   # skor di [ambang-0.15, ambang) = "tidak yakin": petani diminta cek lahan
HUJAN_TUNDA_MM = 1.0            # aturan sistem: prakiraan >= 1 mm dalam 6 jam -> tunda siram
JEDA_CV_BARIS = 72              # 24 jam x 3 zona antara bagian latih dan bagian nilai tiap lipatan
FITUR_TANPA_AMBANG = [c for c in FEATURE_COLUMNS_F02 if c not in ("selisih_ambang", "ambang_siram")]


def _rf(depth):
    return RandomForestClassifier(n_estimators=200, max_depth=depth, min_samples_leaf=3,
                                  class_weight="balanced", random_state=42, n_jobs=-1)


def _lr():
    return make_pipeline(StandardScaler(), LogisticRegression(class_weight="balanced", max_iter=5000))


KANDIDAT = {
    "logistic_regression": _lr,
    "random_forest_kedalaman_4": lambda: _rf(4),
    "random_forest_kedalaman_6": lambda: _rf(6),
    "random_forest_kedalaman_10": lambda: _rf(10),
}
KEDALAMAN = {"random_forest_kedalaman_4": 4, "random_forest_kedalaman_6": 6, "random_forest_kedalaman_10": 10}


def _ringkas(y, pred, skor=None):
    cm = confusion_matrix(y, pred, labels=[0, 1])
    hasil = {**evaluate_classification(y, pred), "tp": int(cm[1, 1]), "fn": int(cm[1, 0]),
             "tn": int(cm[0, 0]), "fp": int(cm[0, 1])}
    if skor is not None and y.sum() > 0:
        hasil["pr_auc"] = round(float(average_precision_score(y, skor)), 3)
    return hasil


def _validasi_silang(dev, kolom):
    """Validasi silang deret waktu. Lipatan tanpa kasus positif (di latih atau di nilai) tidak dihitung."""
    X, y = dev[kolom].values, dev[TARGET_F02].astype(int).values
    hasil = {nama: {"precision": [], "recall": [], "f1": [], "pr_auc": []} for nama in KANDIDAT}
    positif_per_lipatan, dipakai = [], 0
    for tr, va in TimeSeriesSplit(n_splits=5, gap=JEDA_CV_BARIS).split(X):
        positif_per_lipatan.append(int(y[va].sum()))
        if y[va].sum() == 0 or y[tr].sum() == 0:
            continue
        dipakai += 1
        for nama, buat in KANDIDAT.items():
            model = buat().fit(X[tr], y[tr])
            skor = model.predict_proba(X[va])[:, 1]
            pred = (skor >= AMBANG_KEPUTUSAN).astype(int)
            hasil[nama]["precision"].append(precision_score(y[va], pred, zero_division=0))
            hasil[nama]["recall"].append(recall_score(y[va], pred, zero_division=0))
            hasil[nama]["f1"].append(f1_score(y[va], pred, zero_division=0))
            hasil[nama]["pr_auc"].append(average_precision_score(y[va], skor))
    ringkasan = {nama: {k: ({"rata": round(float(np.mean(v)), 3), "simpang_baku": round(float(np.std(v)), 3)} if v else None)
                        for k, v in met.items()} for nama, met in hasil.items()}
    return ringkasan, dipakai, positif_per_lipatan


def _alasan(cv, test_lr, test_rf, n_lipatan):
    """Teks alasan dibuat dari angka, bukan ditulis manual."""
    def rata(nama):
        v = cv[nama]["pr_auc"]
        return v["rata"] if v else float("nan")
    lr_cv, rf_cv = rata("logistic_regression"), rata("random_forest_terpilih")
    f_lr, f_rf = test_lr["f1"], test_rf["f1"]
    if f_lr - f_rf > 0.01 and lr_cv >= rf_cv:
        banding = "Logistic Regression lebih baik daripada Random Forest"
    elif f_rf - f_lr > 0.01 and rf_cv >= lr_cv:
        banding = "Random Forest lebih baik daripada Logistic Regression"
    else:
        banding = "Logistic Regression dan Random Forest berbeda tipis atau tidak konsisten antara validasi silang dan data uji"
    return (
        f"Pada data simulasi ini {banding}: F1 uji {f_lr:.3f} (LR) vs {f_rf:.3f} (RF), "
        f"PR-AUC validasi silang {lr_cv:.3f} (LR) vs {rf_cv:.3f} (RF). "
        f"Random Forest tetap dipakai sebagai model produksi karena keputusan produk, bukan karena skornya paling tinggi: "
        f"satu keluarga model dengan F-01 sehingga pemeliharaan lebih sederhana, dan diharapkan lebih mampu menangkap hubungan "
        f"non-linier pada data lapangan. Validasi silang hanya memakai {n_lipatan} lipatan yang berisi kasus positif sehingga "
        f"hasilnya berisik. Seluruh angka dari data simulasi dan perlu diuji ulang dengan data sensor nyata."
    )


def train_f02_models():
    os.makedirs(MODEL_DIR, exist_ok=True)

    df_clean, _ = clean_sensor_data()
    matriks = siapkan_matriks_latih(df_clean)
    train_df, val_df, test_df = split_data_time_based(matriks)
    dev = pd.concat([train_df, val_df]).sort_values("timestamp").reset_index(drop=True)   # 85% awal

    y_dev = dev[TARGET_F02].astype(int).values
    y_test = test_df[TARGET_F02].astype(int).values

    def distribusi(y):
        return {"total": int(len(y)), "kelas_0_tidak_perlu": int((y == 0).sum()),
                "kelas_1_perlu": int((y == 1).sum()), "persen_kelas_1": round(float((y == 1).mean() * 100), 2)}

    # 1. Pemilihan konfigurasi RF lewat validasi silang (tanpa data uji)
    cv, n_lipatan, positif_lipatan = _validasi_silang(dev, FEATURE_COLUMNS_F02)
    kandidat_rf = {n: cv[n]["pr_auc"]["rata"] for n in KEDALAMAN if cv[n]["pr_auc"]}
    rf_terpilih = max(kandidat_rf, key=kandidat_rf.get) if kandidat_rf else "random_forest_kedalaman_6"
    cv["random_forest_terpilih"] = cv[rf_terpilih]
    print(f"[F-02] Validasi silang: {n_lipatan} lipatan dipakai, positif per lipatan {positif_lipatan}; RF terpilih {rf_terpilih}")

    # 2. Latih pada 85% awal, nilai data uji SEKALI
    def latih_nilai(kolom, buat):
        model = buat().fit(dev[kolom].values, y_dev)
        skor = model.predict_proba(test_df[kolom].values)[:, 1]
        return model, skor, (skor >= AMBANG_KEPUTUSAN).astype(int)

    rf, skor_rf, pred_rf = latih_nilai(FEATURE_COLUMNS_F02, KANDIDAT[rf_terpilih])
    lr, skor_lr, pred_lr = latih_nilai(FEATURE_COLUMNS_F02, KANDIDAT["logistic_regression"])
    eval_rf, eval_lr = _ringkas(y_test, pred_rf, skor_rf), _ringkas(y_test, pred_lr, skor_lr)

    pred_aturan = (test_df["kelembaban_tanah"] < test_df["ambang_siram"]).astype(int).values
    eval_aturan = _ringkas(y_test, pred_aturan)

    # Sistem utuh = model + aturan hujan eksplisit (seperti di inferensi); prakiraan di data uji = prakiraan simulasi
    pred_sistem = ((skor_rf >= AMBANG_KEPUTUSAN) & (test_df["prakiraan_hujan_6j"].values < HUJAN_TUNDA_MM)).astype(int)
    eval_sistem = _ringkas(y_test, pred_sistem)

    # 3. Pembanding: dengan prakiraan hujan (bocor) dan tanpa fitur ambang
    _, skor_rf_bocor, pred_rf_bocor = latih_nilai(FEATURE_COLUMNS, KANDIDAT[rf_terpilih])
    _, skor_lr_bocor, pred_lr_bocor = latih_nilai(FEATURE_COLUMNS, KANDIDAT["logistic_regression"])
    _, skor_rf_tanpa_ambang, pred_rf_tanpa_ambang = latih_nilai(FITUR_TANPA_AMBANG, KANDIDAT[rf_terpilih])
    _, skor_lr_tanpa_ambang, pred_lr_tanpa_ambang = latih_nilai(FITUR_TANPA_AMBANG, KANDIDAT["logistic_regression"])
    ablasi = {
        "random_forest_dengan_prakiraan_BOCOR": _ringkas(y_test, pred_rf_bocor, skor_rf_bocor),
        "logistic_regression_dengan_prakiraan_BOCOR": _ringkas(y_test, pred_lr_bocor, skor_lr_bocor),
        "random_forest_tanpa_fitur_ambang": _ringkas(y_test, pred_rf_tanpa_ambang, skor_rf_tanpa_ambang),
        "logistic_regression_tanpa_fitur_ambang": _ringkas(y_test, pred_lr_tanpa_ambang, skor_lr_tanpa_ambang),
        "keterangan": (
            "BOCOR = memakai prakiraan_hujan_6j/24j sebagai fitur. Di data simulasi prakiraan dibuat dari hujan masa depan "
            "(yang juga menentukan label) sehingga skor naik tidak jujur; angka ini hanya pembanding, bukan hasil yang dilaporkan. "
            "Tanpa fitur ambang (selisih_ambang dan ambang_siram) skor turun jauh karena label dibuat dari aturan ambang: "
            "performa model F-02 sebagian besar menunjukkan kemampuan meniru aturan itu."
        ),
    }

    print(f"[F-02] Aturan ambang : {eval_aturan}")
    print(f"[F-02] Logistic Reg. : {eval_lr}")
    print(f"[F-02] Random Forest : {eval_rf}  (ambang skor {AMBANG_KEPUTUSAN})")
    print(f"[F-02] RF + aturan hujan: {eval_sistem}")

    batas_bawah = max(0.0, AMBANG_KEPUTUSAN - LEBAR_PITA_TIDAK_YAKIN)
    tidak_yakin = (skor_rf >= batas_bawah) & (skor_rf < AMBANG_KEPUTUSAN)
    pentingnya = sorted(zip(FEATURE_COLUMNS_F02, rf.feature_importances_), key=lambda x: -x[1])
    joblib.dump(rf, MODEL_PATH, compress=3)

    idx = int(np.argmax(skor_rf))   # contoh kasus perlu siram dengan skor tertinggi
    baris = test_df.iloc[idx]
    contoh = {
        "zona_id": str(baris["zona_id"]),
        "timestamp": str(baris["timestamp"]),
        "X_masukan": {k: round(float(baris[k]), 3) for k in FEATURE_COLUMNS_F02},
        "y_aktual": int(baris[TARGET_F02]),
        "skor_perlu_siram": round(float(skor_rf[idx]), 3),
        "keputusan": "perlu" if skor_rf[idx] >= AMBANG_KEPUTUSAN else "tidak_perlu",
    }

    metrics = {
        "fitur_id": "F-02",
        "nama_fitur": "Klasifikasi keputusan irigasi (perlu / tidak perlu)",
        "tanggal_latih": str(pd.Timestamp.now()),
        "model_terpilih": "random_forest_classifier",
        "konfigurasi_rf_terpilih": rf_terpilih,
        "jenis_data": "sintetis (generator, bukan pengukuran lapangan)",
        "x_fitur": [{"nama": k, "keterangan": KETERANGAN_FITUR[k]} for k in FEATURE_COLUMNS_F02],
        "catatan_fitur": "Prakiraan hujan TIDAK menjadi fitur model. Hujan ditangani aturan eksplisit: prakiraan >= 1 mm dalam 6 jam -> tunda siram.",
        "y_target": ("1 = kelembaban tanah turun di bawah ambang tanaman dalam 6 jam ke depan DAN hujan nyata 6 jam ke depan < 1 mm; "
                     "0 = selain itu"),
        "ambang_keputusan_skor": AMBANG_KEPUTUSAN,
        "ambang_tidak_yakin_bawah": round(batas_bawah, 2),
        "cara_memilih_ambang": "Tetap 0.5. Kasus positif di validasi terlalu sedikit untuk menyetel ambang.",
        "distribusi_sampel": {"pengembangan_train_plus_validasi": distribusi(y_dev), "test": distribusi(y_test)},
        "validasi_silang_deret_waktu": {
            "jumlah_lipatan_dipakai": n_lipatan,
            "positif_per_lipatan_nilai": positif_lipatan,
            "catatan": "Lipatan tanpa kasus positif tidak dihitung. Simpangan baku besar = hasil berisik.",
            "hasil": cv,
        },
        "perbandingan_model": {
            "baseline_aturan_ambang": eval_aturan,
            "logistic_regression": eval_lr,
            "random_forest_classifier": eval_rf,
            "sistem_random_forest_plus_aturan_hujan": eval_sistem,
        },
        "ablasi": ablasi,
        "persen_uji_tidak_yakin": round(float(tidak_yakin.mean() * 100), 1),
        "alasan_pemilihan": _alasan(cv, eval_lr, eval_rf, n_lipatan),
        "fitur_terpenting": {k: round(float(v), 4) for k, v in pentingnya[:6]},
        "contoh_masukan_keluaran": contoh,
        "catatan": [
            "Seluruh angka dari data sintetis. Belum divalidasi dengan sensor fisik.",
            "Skor adalah proporsi suara pohon, bukan probabilitas terkalibrasi.",
            "Label dibangun dari aturan ambang tanaman yang diterapkan ke kelembaban masa depan di data simulasi, sehingga skor menunjukkan kemampuan meniru aturan itu (lihat ablasi tanpa fitur ambang).",
            "Data uji dinilai sekali setelah model dipilih lewat validasi silang.",
        ],
        "kriteria_produk": {
            "target_recall_perlu": f">= {TARGET_RECALL}",
            "hasil_recall_dilaporkan": eval_rf["recall"],
            "status_kriteria": "TERCAPAI" if eval_rf["recall"] >= TARGET_RECALL else "BELUM TERCAPAI",
            "catatan": "Dilaporkan sebagai hasil, tidak dipakai untuk memilih atau menyetel model.",
        },
    }
    with open(METRICS_PATH, "w") as f:
        json.dump(metrics, f, indent=2, ensure_ascii=False)
    print(f"[F-02] Model dan metrik disimpan di {MODEL_DIR} ({os.path.getsize(MODEL_PATH)/1e6:.1f} MB)")
    return rf, metrics


if __name__ == "__main__":
    train_f02_models()
