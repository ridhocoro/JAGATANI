"""
Script Pelatihan Model Diagnosa Penyakit Tanaman On-Device (MobileNetV3 -> TFLite)
Untuk dijalankan di Google Colab (GPU) atau PC dengan TensorFlow 2.x.

Struktur folder dataset yang diharapkan:
dataset_daun/
├── padi_sehat/
├── padi_defisiensi_nitrogen/
├── padi_hawar_daun/
├── padi_blast/
├── jagung_sehat/
├── jagung_karat_daun/
├── jagung_hawar_daun/
├── cabai_sehat/
├── cabai_bercak_daun/
├── cabai_embun_tepung/
├── cabai_antraknosa/
└── cabai_keriting_kuning/

Setelah selesai, salin file output:
  - plant_disease.tflite -> assets/models/plant_disease.tflite
  - labels.txt           -> assets/models/labels.txt
"""

import os
import tensorflow as tf
from tensorflow.keras import layers, models

DATASET_DIR = "dataset_daun"
IMG_SIZE = (224, 224)
BATCH_SIZE = 32
EPOCHS = 15
OUTPUT_TFLITE = "plant_disease.tflite"
OUTPUT_LABELS = "labels.txt"


def train_and_export_tflite():
    if not os.path.exists(DATASET_DIR):
        raise FileNotFoundError(
            f"Folder '{DATASET_DIR}' tidak ditemukan. "
            "Siapkan folder dataset gambar daun per kelas terlebih dahulu."
        )

    train_ds = tf.keras.utils.image_dataset_from_directory(
        DATASET_DIR,
        validation_split=0.2,
        subset="training",
        seed=42,
        image_size=IMG_SIZE,
        batch_size=BATCH_SIZE,
    )
    val_ds = tf.keras.utils.image_dataset_from_directory(
        DATASET_DIR,
        validation_split=0.2,
        subset="validation",
        seed=42,
        image_size=IMG_SIZE,
        batch_size=BATCH_SIZE,
    )

    class_names = train_ds.class_names
    print(f"Kelas terdeteksi ({len(class_names)}): {class_names}")

    AUTOTUNE = tf.data.AUTOTUNE
    train_ds = train_ds.prefetch(buffer_size=AUTOTUNE)
    val_ds = val_ds.prefetch(buffer_size=AUTOTUNE)

    data_augmentation = tf.keras.Sequential([
        layers.RandomFlip("horizontal_and_vertical"),
        layers.RandomRotation(0.2),
        layers.RandomZoom(0.15),
        layers.RandomContrast(0.15),
    ])

    base_model = tf.keras.applications.MobileNetV3Small(
        input_shape=(224, 224, 3),
        include_top=False,
        weights="imagenet",
    )
    base_model.trainable = False

    inputs = layers.Input(shape=(224, 224, 3))
    x = data_augmentation(inputs)
    # MobileNetV3Small bawaan Keras sudah menyertakan rescaling internal untuk input RGB [0, 255]
    x = base_model(x, training=False)
    x = layers.GlobalAveragePooling2D()(x)
    x = layers.Dropout(0.25)(x)
    outputs = layers.Dense(len(class_names), activation="softmax")(x)

    model = models.Model(inputs, outputs)
    model.compile(
        optimizer=tf.keras.optimizers.Adam(learning_rate=1e-3),
        loss="sparse_categorical_crossentropy",
        metrics=["accuracy"],
    )

    callbacks = [
        tf.keras.callbacks.EarlyStopping(
            monitor="val_loss", patience=4, restore_best_weights=True
        ),
        tf.keras.callbacks.ReduceLROnPlateau(
            monitor="val_loss", factor=0.3, patience=2, min_lr=1e-6
        ),
    ]

    # Tahap 1: Latih head klasifikasi
    model.fit(train_ds, validation_data=val_ds, epochs=EPOCHS, callbacks=callbacks)

    # Tahap 2: Fine-tuning 40% layer teratas agar menangkap tekstur bintik mikroskopis daun
    base_model.trainable = True
    fine_tune_at = int(len(base_model.layers) * 0.6)
    for layer in base_model.layers[:fine_tune_at]:
        layer.trainable = False

    model.compile(
        optimizer=tf.keras.optimizers.Adam(learning_rate=1e-5),
        loss="sparse_categorical_crossentropy",
        metrics=["accuracy"],
    )
    model.fit(train_ds, validation_data=val_ds, epochs=10, callbacks=callbacks)

    # Ekspor ke TensorFlow Lite dengan Float16 Quantization (tetap ringan namun detail bintik terjaga)
    converter = tf.lite.TFLiteConverter.from_keras_model(model)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    converter.target_spec.supported_types = [tf.float16]
    tflite_model = converter.convert()

    with open(OUTPUT_TFLITE, "wb") as f:
        f.write(tflite_model)

    with open(OUTPUT_LABELS, "w", encoding="utf-8") as f:
        for name in class_names:
            f.write(f"{name}\n")

    print(f"Berhasil! Model disimpan ke {OUTPUT_TFLITE} dan label ke {OUTPUT_LABELS}.")


if __name__ == "__main__":
    train_and_export_tflite()
