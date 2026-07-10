from ultralytics import YOLO

model = YOLO("./PT/4.pt")
model.export(format="onnx")
