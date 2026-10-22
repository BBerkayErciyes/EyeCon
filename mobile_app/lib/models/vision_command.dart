
enum VisionAction {
  findItem,
  readText,
  detectObjects,
  describeScene,
  unknown,
}

class VisionCommand {
  final VisionAction action;
  final String? targetClass;

  const VisionCommand({
    required this.action,
    this.targetClass,
  });
}
