import 'dart:io';

bool isPathSegment(String value) =>
    value.isNotEmpty && !value.contains('/') && !value.contains('\\');

bool isRelativePath(String value) =>
    value.isNotEmpty &&
    !value.startsWith('/') &&
    !value.contains('\\') &&
    !value.contains('%') &&
    !value.contains('?') &&
    !value.contains('#') &&
    !value.contains(':') &&
    !value
        .split('/')
        .any((part) => part.isEmpty || part == '.' || part == '..');

Future<bool> isWithinRepository(Directory root, FileSystemEntity entity) async {
  try {
    final resolvedRoot = await root.resolveSymbolicLinks();
    var candidate = entity.absolute.path;
    while (true) {
      final type = await FileSystemEntity.type(candidate, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        final resolved = switch (type) {
          FileSystemEntityType.directory => await Directory(
            candidate,
          ).resolveSymbolicLinks(),
          FileSystemEntityType.file => await File(
            candidate,
          ).resolveSymbolicLinks(),
          FileSystemEntityType.link => await Link(
            candidate,
          ).resolveSymbolicLinks(),
          _ => candidate,
        };
        return _pathWithin(resolvedRoot, resolved);
      }
      final parent = File(candidate).parent.path;
      if (parent == candidate) return false;
      candidate = parent;
    }
  } on FileSystemException {
    return false;
  }
}

bool _pathWithin(String root, String candidate) {
  if (candidate == root) return true;
  final prefix = root.endsWith(Platform.pathSeparator)
      ? root
      : '$root${Platform.pathSeparator}';
  return candidate.startsWith(prefix);
}

String relativePath(Directory root, FileSystemEntity entity) {
  final rootPath = root.absolute.path.endsWith(Platform.pathSeparator)
      ? root.absolute.path
      : '${root.absolute.path}${Platform.pathSeparator}';
  return entity.absolute.path.substring(rootPath.length);
}
