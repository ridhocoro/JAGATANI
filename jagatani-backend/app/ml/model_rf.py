"""
Pembungkus Random Forest untuk F-01.

Model memprediksi PERUBAHAN kelembaban (kelembaban jam t+h dikurangi kelembaban sekarang), bukan nilai mutlaknya.
Alasannya: pohon keputusan tidak bisa mengeluarkan nilai di luar rentang yang pernah dilihat, dan perubahan
kelembaban lebih stabil antar zona daripada nilainya. Hasil akhir = kelembaban sekarang + perubahan prediksi.

Kolom pertama X harus kelembaban_tanah (FEATURE_COLUMNS[0]).
"""
import numpy as np
from sklearn.ensemble import RandomForestRegressor


class RandomForestPerubahan:
    def __init__(self, **kwargs):
        self.rf = RandomForestRegressor(**kwargs)
        self.feature_importances_ = None

    def fit(self, X: np.ndarray, y_mutlak: np.ndarray) -> "RandomForestPerubahan":
        sekarang = X[:, [0]]
        self.rf.fit(X, y_mutlak - sekarang)
        self.feature_importances_ = self.rf.feature_importances_
        return self

    def predict(self, X: np.ndarray) -> np.ndarray:
        return X[:, [0]] + self.rf.predict(X)
