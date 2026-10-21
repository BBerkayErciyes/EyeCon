import cv2
from ultralytics import YOLO

def main():
    # 1. Load the standard PyTorch model for PC testing
    # Note: We use the base .pt model on Windows because .tflite/.mlpackage are for mobile platforms
    print("[INFO] Loading YOLO26n model...")
    
    # Path depends on where you run the script. Assuming run from 'ai_vision_models' root:
    model_path = "yolo26n.pt" 
    try:
        model = YOLO(model_path)
    except Exception as e:
        print(f"[ERROR] Could not load model from {model_path}. Make sure the file exists.")
        return

    # 2. Open the default webcam (Index 0 is usually the built-in laptop camera)
    print("[INFO] Starting webcam... Press 'q' to exit.")
    cap = cv2.VideoCapture(0)

    if not cap.isOpened():
        print("[ERROR] Cannot access the webcam. Check permissions or camera index.")
        return

    while True:
        # 3. Read frame-by-frame
        success, frame = cap.read()
        if not success:
            print("[ERROR] Failed to grab frame from camera.")
            break

        # 4. Run real-time inference
        # stream=True is highly recommended for video/camera feeds to avoid memory leaks
        results = model(frame, stream=True, verbose=False)

        # 5. Draw bounding boxes on the frame
        for result in results:
            # result.plot() automatically draws boxes, labels, and confidence scores
            annotated_frame = result.plot()

        # 6. Display the resulting frame
        cv2.imshow("EyeCon - YOLO26n Live Test", annotated_frame)

        # 7. Listen for 'q' key to quit
        if cv2.waitKey(1) & 0xFF == ord('q'):
            print("\n[INFO] 'q' pressed. Exiting real-time test...")
            break

    # Release resources cleanly
    cap.release()
    cv2.destroyAllWindows()
    print("[SUCCESS] Camera closed cleanly.")

if __name__ == "__main__":
    main()