// file_native.dart in the web player, which saves nothing: no system to ask.

abstract final class FileNative {
  static void keepMarks(String from, String to) {}
  static void putOnDisk(String path) {}
}
