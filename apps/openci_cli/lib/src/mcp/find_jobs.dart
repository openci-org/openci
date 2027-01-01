import 'build_api.dart';
import 'job_summary.dart';

const _resultLimit = 20;

class _JobSearch {
  const _JobSearch(
    this.origin,
    this.owner,
    this.repo,
    this.pullRequest,
    this.commit,
  );

  final String origin;
  final String owner;
  final String repo;
  final int? pullRequest;
  final String? commit;

  factory _JobSearch.parse(Map<String, Object?> args) {
    final prUrl = args['pr_url'] as String?;
    final repo = args['repository'] as String?;
    final commit = (args['commit_sha'] as String?)?.toLowerCase();
    if ((prUrl == null) == (repo == null) ||
        (prUrl == null && commit == null)) {
      throw const BuildReadException(
        'Pass pr_url (optionally with commit_sha), or repository and commit_sha.',
      );
    }
    final raw = prUrl ?? repo!;
    final shortName = RegExp(r'^[\w.-]+/[\w.-]+$');
    final uri = Uri.tryParse(
      prUrl == null && shortName.hasMatch(raw)
          ? 'https://github.com/$raw'
          : raw,
    );
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const BuildReadException(
        'Use an HTTPS GitHub repository or pull request URL.',
      );
    }
    final parts = uri.pathSegments.toList();
    if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
    var repoIndex = parts.length - 1;
    int? number;
    if (prUrl != null) {
      final pull = parts.lastIndexOf('pull');
      if (pull >= 2 &&
          pull + 1 < parts.length &&
          RegExp(r'^[1-9][0-9]{0,15}$').hasMatch(parts[pull + 1])) {
        number = int.parse(parts[pull + 1]);
      }
      if (number == null) {
        throw const BuildReadException(
          'Expected a URL ending in /owner/repo/pull/NUMBER or its PR tab.',
        );
      }
      repoIndex = pull - 1;
    }
    if (repoIndex < 1 ||
        !shortName.hasMatch('${parts[repoIndex - 1]}/${parts[repoIndex]}')) {
      throw const BuildReadException('Invalid GitHub owner or repository.');
    }
    final origin = Uri(
      scheme: 'https',
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      pathSegments: parts.take(repoIndex - 1),
    ).toString().replaceFirst(RegExp(r'/$'), '');
    return _JobSearch(
      origin,
      parts[repoIndex - 1],
      parts[repoIndex].replaceFirst(RegExp(r'\.git$'), ''),
      number,
      commit,
    );
  }
}

Future<Map<String, Object?>> findJobs(
  BuildApi api,
  Map<String, Object?> args,
) async {
  final search = _JobSearch.parse(args);
  final cursor = (args['cursor'] as String?)?.split(':');
  final offset = cursor == null ? 0 : int.parse(cursor.last);
  final rows = await api.find(
    origin: search.origin,
    repository: '${search.owner}/${search.repo}',
    pull: search.pullRequest,
    commit: search.commit,
    offset: offset,
  );
  return _page(rows, offset);
}

Map<String, Object?> _page(List<Map<String, dynamic>> matches, int offset) => {
  'jobs': [
    for (final job in matches.take(_resultLimit))
      JobSummary.fromJson(job).toJson(),
  ],
  if (matches.length > _resultLimit)
    'next_cursor': 'jobs:${offset + _resultLimit}',
};
