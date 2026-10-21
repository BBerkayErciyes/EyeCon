import time
import numpy as np
from ultralytics import YOLO

def run_benchmark():
    model_path = "weights/yolo26n_int8.tflite"
    print(f"[INFO] Loading model for benchmarking: {model_path}")
    
    try:
        # Load the exported TFLite model
        model = YOLO(model_path)
    except Exception as e:
        print(f"[ERROR] Failed to load model. Ensure tensorflow is installed.\n{e}")
        return

    # Generate a dummy 640x640 RGB image to simulate camera feed
    dummy_frame = np.random.randint(0, 255, (640, 640, 3), dtype=np.uint8)

    print("[INFO] Warming up the CPU/NPU (10 frames)...")
    for _ in range(10):
        model(dummy_frame, verbose=False)

    print("[INFO] Running benchmark for 100 iterations...")
    iterations = 100
    start_time = time.time()

    for _ in range(iterations):
        model(dummy_frame, verbose=False)

    end_time = time.time()
    
    # Calculate metrics for SRS Report
    total_time = end_time - start_time
    avg_latency_ms = (total_time / iterations) * 1000
    fps = 1000 / avg_latency_ms

    # Print professional metrics
    print("\n" + "="*45)
    print("🚀 YOLO26n INT8 BENCHMARK RESULTS")
    print("="*45)
    print(f"Target Hardware : Local CPU (Reference only)")
    print(f"Resolution      : 640x640")
    print(f"Total Frames    : {iterations}")
    print(f"Avg Latency     : {avg_latency_ms:.2f} ms")
    print(f"Estimated FPS   : {fps:.2f} FPS")
    print("="*45)

    if avg_latency_ms < 50:
        print("[SUCCESS] Requirement Met: Latency is under 50ms (SRS Standard).")
    else:
        print("[INFO] Note: Mobile NNAPI/GPU will yield much lower latency than PC CPU.")

if __name__ == "__main__":
    run_benchmark()