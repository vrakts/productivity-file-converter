import '../util.dart';

/// Reads the relationships of an OOXML part and returns
/// relationship id -> absolute part path inside the package.
Map<String, String> readRels(ZipPackage pkg, String partPath) {
  final slash = partPath.lastIndexOf('/');
  final dir = slash >= 0 ? partPath.substring(0, slash) : '';
  final file = partPath.substring(slash + 1);
  final relsPath = dir.isEmpty ? '_rels/$file.rels' : '$dir/_rels/$file.rels';
  final doc = pkg.xml(relsPath);
  if (doc == null) return {};
  final map = <String, String>{};
  for (final r in doc.rootElement.childrenNamed('Relationship')) {
    final id = r.attr('Id');
    final target = r.attr('Target');
    if (id == null || target == null || r.attr('TargetMode') == 'External') {
      continue;
    }
    map[id] = resolvePartPath(dir, target);
  }
  return map;
}

/// Relationship type of each id (used to find notes slides etc).
Map<String, String> readRelTypes(ZipPackage pkg, String partPath) {
  final slash = partPath.lastIndexOf('/');
  final dir = slash >= 0 ? partPath.substring(0, slash) : '';
  final file = partPath.substring(slash + 1);
  final doc = pkg.xml(dir.isEmpty ? '_rels/$file.rels' : '$dir/_rels/$file.rels');
  if (doc == null) return {};
  return {
    for (final r in doc.rootElement.childrenNamed('Relationship'))
      if (r.attr('Id') != null) r.attr('Id')!: r.attr('Type') ?? ''
  };
}

String resolvePartPath(String baseDir, String target) {
  if (target.startsWith('/')) return target.substring(1);
  final parts = baseDir.isEmpty ? <String>[] : baseDir.split('/');
  for (final seg in target.split('/')) {
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (seg != '.' && seg.isNotEmpty) {
      parts.add(seg);
    }
  }
  return parts.join('/');
}
