String recordingComment(List<String> urls) {
  if (urls.isEmpty || urls.any((url) => url.isEmpty)) {
    throw StateError('Android Patrol produced no recording URL.');
  }
  if (urls.length == 1) return '[Watch recording](${urls.single})';
  return urls.indexed
      .map((entry) => '${entry.$1 + 1}. [Watch recording](${entry.$2})')
      .join('\n');
}
