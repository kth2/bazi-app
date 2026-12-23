/// Restoring is a web feature; other builds have no picker wired up.
Future<String?> pickJsonFile() async =>
    throw UnsupportedError('当前平台不支持从文件恢复');

Future<void> requestPersistentStorage() async {}
