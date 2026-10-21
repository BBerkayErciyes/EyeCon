from ultralytics import YOLO
import os
import shutil

def main():
    # Ağırlıkların kaydedileceği klasör
    WEIGHTS_DIR = "weights"
    os.makedirs(WEIGHTS_DIR, exist_ok=True)

    print("[INFO] Loading the pre-trained YOLO26n model...")
    model = YOLO("yolo26n.pt") 

    # --- iOS (CoreML) EXPORT KAPATILDI ---
    # Windows'ta hata verdiği için bu kısmı yorum satırına aldık.
    # Apple (CoreML) modelini zaten Colab'den üretip indirmiştik.
    
    # --- Android (TFLite) EXPORT ---
    print("\n[INFO] Starting export process for Android (TFLite format)...")
    model.export(
        format="tflite",
        int8=True  
    )

    print("\n[INFO] Organizing exported files...")
    try:
        # Üretilen tflite dosyasını weights klasörüne taşı
        if os.path.exists("yolo26n_saved_model/yolo26n_int8.tflite"):
            shutil.move("yolo26n_saved_model/yolo26n_int8.tflite", f"{WEIGHTS_DIR}/yolo26n_int8.tflite")
            print(f"[SUCCESS] Export complete! TFLite model is saved in '{WEIGHTS_DIR}'.")
    except Exception as e:
        print(f"[WARNING] Could not move files manually. Error: {e}")

if __name__ == "__main__":
    main()