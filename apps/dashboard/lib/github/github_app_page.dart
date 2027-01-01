import 'dart:async';

import 'package:dashboard/app_strings.dart';
import 'package:dashboard/github/github_app_api.dart';
import 'package:dashboard/github/github_layout.dart';
import 'package:dashboard/team/supabase_teams.dart';
import 'package:dashboard/utilities/snack_bar_extension.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

enum _Page {
  start,
  permissions,
  waiting,
  cancelled,
  failed,
  choose,
  missing,
  settings,
  manage,
  access,
  confirm,
  done,
}

class GitHubAppPage extends StatefulWidget {
  const GitHubAppPage({
    super.key,
    required this.api,
    required this.team,
    this.repository,
    this.reauthorize = false,
    this.onSwitchTeam,
  });
  final GitHubAppApi api;
  final SupabaseTeam team;
  final GitHubRepository? repository;
  final bool reauthorize;
  final VoidCallback? onSwitchTeam;

  @override
  State<GitHubAppPage> createState() => _GitHubAppPageState();
}

class _GitHubAppPageState extends State<GitHubAppPage> {
  late GitHubRepository? connected = widget.repository;
  late _Page page = connected == null
      ? _Page.start
      : connected!.needsAuthorization
      ? _Page.access
      : _Page.manage;
  _Page beforeSettings = _Page.manage;
  GitHubSelection? selection;
  GitHubRepository? selected;
  bool renewing = false;
  bool busy = false;
  int attempt = 0;

  @override
  void initState() {
    super.initState();
    if (widget.reauthorize) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(authenticate(renew: true));
      });
    }
  }

  void discard() {
    final current = selection;
    if (current != null) unawaited(widget.api.cancel(current.reference));
    selection = null;
    selected = null;
  }

  @override
  void dispose() {
    discard();
    super.dispose();
  }

  void show(_Page next) => setState(() => page = next);
  void close() => Navigator.of(context).pop();

  void back() {
    if (busy) return;
    switch (page) {
      case _Page.manage:
      case _Page.start:
        close();
      case _Page.permissions:
        show(_Page.start);
      case _Page.waiting:
        attempt++;
        show(_Page.cancelled);
      case _Page.missing:
        show(_Page.choose);
      case _Page.settings:
        show(beforeSettings);
      case _Page.done:
        show(_Page.manage);
      case _Page.access:
        if (connected?.needsAuthorization == true) {
          close();
        } else {
          show(_Page.manage);
        }
      case _Page.cancelled:
      case _Page.failed:
      case _Page.confirm:
      case _Page.choose:
        discard();
        show(
          connected == null
              ? _Page.start
              : connected!.needsAuthorization
              ? _Page.access
              : _Page.manage,
        );
    }
  }

  Future<void> authenticate({bool renew = false}) async {
    if (busy || page == _Page.waiting) return;
    discard();
    final current = ++attempt;
    renewing = renew;
    show(_Page.waiting);
    try {
      final result = await widget.api.authenticate(
        renewId: renew ? connected!.repositoryId : null,
      );
      if (!mounted || attempt != current) {
        if (result != null) unawaited(widget.api.cancel(result.reference));
        return;
      }
      if (result == null) {
        show(_Page.cancelled);
        return;
      }
      selection = result;
      selected = result.repositories.firstOrNull;
      if (!renew) {
        show(_Page.choose);
      } else if (selected?.repositoryId == connected!.repositoryId) {
        show(_Page.confirm);
      } else {
        discard();
        show(_Page.access);
      }
    } catch (_) {
      if (mounted && attempt == current) show(_Page.failed);
    }
  }

  Future<void> refresh() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await widget.api.refresh(selection!.reference);
      if (!mounted) return;
      selection = result;
      selected = result.repositories.firstOrNull;
      show(_Page.choose);
    } catch (_) {
      if (mounted) show(_Page.failed);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm() async {
    if (busy || selected == null) return;
    setState(() => busy = true);
    try {
      final result = await widget.api.confirm(
        selection!.reference,
        selected!,
        ciConsent: !renewing,
      );
      if (!mounted) return;
      selection = null;
      connected = result;
      show(_Page.done);
    } on FunctionException catch (error) {
      if (!mounted) return;
      if (error.status == 409) {
        show(renewing ? _Page.access : _Page.missing);
      } else {
        show(_Page.failed);
      }
    } catch (_) {
      if (mounted) {
        context.showSnackBarMessage(
          context.t.team.gitHubConnectionConfirmFailed,
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> changeAccess() async {
    if (busy) return;
    final previous = page;
    try {
      if (await widget.api.settings()) {
        if (mounted && previous == page) {
          beforeSettings = previous;
          show(_Page.settings);
        }
        return;
      }
    } catch (_) {
      // The browser may be unavailable on this platform.
    }
    if (mounted) {
      context.showSnackBarMessage(
        context.t.team.gitHubAppInstallationOpenFailed,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t.githubApp;
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final team = widget.team.name;
    final root =
        page == _Page.start ||
        page == _Page.manage ||
        (page == _Page.access && connected?.needsAuthorization == true);
    Widget layout(
      List<Widget> content, {
      String? title,
      int? step,
      List<Widget> actions = const [],
      bool center = false,
    }) => PopScope(
      canPop: root && !busy,
      onPopInvokedWithResult: (popped, result) {
        if (!popped) back();
      },
      child: GitHubLayout(
        key: ValueKey(page),
        title: title,
        step: step,
        back: busy ? null : back,
        onFirstStep: back,
        center: center,
        actions: actions,
        children: content,
      ),
    );
    Widget heading(String s, {bool large = false}) => Text(
      s,
      style: large
          ? text.headlineMedium?.copyWith(fontWeight: FontWeight.w500)
          : text.headlineSmall,
    );
    Widget body(String s) => Text(
      s,
      style: text.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
    );
    Widget gap(double height) => SizedBox(height: height);
    Widget primary(String label, VoidCallback? tap, [IconData? icon]) =>
        FilledButton.icon(
          onPressed: busy ? null : tap,
          icon: icon == null ? null : Icon(icon, size: 18),
          label: Text(label, textAlign: TextAlign.center),
        );
    Widget secondary(String label, VoidCallback tap, [IconData? icon]) =>
        TextButton.icon(
          onPressed: busy ? null : tap,
          icon: icon == null ? null : Icon(icon, size: 18),
          label: Text(label, textAlign: TextAlign.center),
        );
    Widget hint(IconData icon, String s) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: colors.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            s,
            style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
          ),
        ),
      ],
    );
    Widget status(String s, {bool connected = false}) => Padding(
      padding: EdgeInsets.only(bottom: connected ? 4 : 0),
      child: Row(
        children: [
          Icon(
            Icons.check_circle_outline,
            size: connected ? 22 : 20,
            color: colors.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              s,
              style: (connected ? text.titleMedium : text.titleSmall)?.copyWith(
                color: colors.primary,
              ),
            ),
          ),
        ],
      ),
    );
    Widget summary() => GitHubCard([
      GitHubTile(Icons.link, connected!.name, t.repository, logo: true),
      GitHubTile(Icons.groups_outlined, t.team, team),
    ]);
    Widget checks() => GitHubCard([
      GitHubTile(Icons.link, t.settings, t.checkSettings, logo: true),
      GitHubTile(Icons.groups_outlined, t.yourAccess, t.checkWrite),
      GitHubTile(Icons.link, t.otherTeam, t.checkTeam),
    ]);
    final login = primary(t.signIn, () => authenticate(), Icons.open_in_new);
    final cancel = secondary(context.t.common.cancel, back);
    final external = Icon(Icons.open_in_new, color: colors.onSurfaceVariant);
    switch (page) {
      case _Page.start:
        return layout(
          [
            gap(4),
            Align(alignment: Alignment.centerLeft, child: githubLogo(48)),
            gap(16),
            heading(t.connect, large: true),
            gap(8),
            body(t.intro),
            gap(28),
            Text(t.team, style: text.titleMedium),
            gap(10),
            GitHubCard([
              GitHubTile(
                Icons.groups_outlined,
                team,
                t.switchTeam,
                avatar: true,
                onTap: () {
                  close();
                  widget.onSwitchTeam?.call();
                },
              ),
            ]),
            gap(24),
            login,
            gap(6),
            secondary(
              t.seeAccess,
              () => show(_Page.permissions),
              Icons.shield_outlined,
            ),
          ],
          step: 1,
          actions: [
            const Divider(height: 1),
            GitHubTile(
              Icons.schedule,
              t.free,
              t.minutes,
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(t.free),
                  content: Text(t.freeDetails),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(context.t.common.close),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      case _Page.permissions:
        return layout(
          [
            heading(t.allow),
            gap(8),
            body(t.allowBody),
            gap(24),
            GitHubCard([
              GitHubTile(Icons.description_outlined, t.read, t.readBody),
              GitHubTile(Icons.account_tree_outlined, t.write, t.writeBody),
            ]),
            gap(24),
            hint(Icons.shield_outlined, t.scope),
          ],
          title: t.required,
          actions: [login, gap(6), secondary(t.back, back)],
        );
      case _Page.waiting:
        return layout(
          [
            Center(child: githubLogo(52)),
            gap(20),
            Text(
              renewing ? t.renewing : t.waiting,
              textAlign: TextAlign.center,
              style: text.titleLarge,
            ),
            gap(18),
            Text(
              t.returnHint,
              textAlign: TextAlign.center,
              style: text.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
            ),
            gap(20),
            Center(
              child: SizedBox.square(
                dimension: 32,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  backgroundColor: colors.secondaryContainer,
                ),
              ),
            ),
          ],
          center: true,
          actions: [secondary(t.cancelAuth, back), gap(8)],
        );
      case _Page.cancelled:
      case _Page.failed:
        return layout([
          gap(12),
          Align(alignment: Alignment.centerLeft, child: githubLogo(48)),
          gap(20),
          heading(page == _Page.failed ? t.failed : t.cancelled),
          gap(8),
          body(t.noChange),
          gap(20),
          primary(
            t.again,
            () => authenticate(renew: renewing),
            Icons.open_in_new,
          ),
          gap(18),
          secondary(t.goBack, back),
        ]);
      case _Page.choose:
        return layout(
          [
            gap(4),
            heading(t.choose, large: true),
            gap(8),
            body(t.chooseBody),
            gap(24),
            GitHubCard([GitHubTile(Icons.groups_outlined, t.team, team)]),
            gap(24),
            status(t.verified),
            gap(12),
            if (selection!.repositories.isEmpty)
              body(context.t.team.gitHubConnectionNoCandidates),
            for (final repo in selection!.repositories) ...[
              GitHubTile(
                Icons.folder_outlined,
                repo.name,
                t.branch(branch: repo.branch),
                selected: repo == selected,
                onTap: busy ? null : () => setState(() => selected = repo),
              ),
              gap(8),
            ],
            secondary(t.missing, () => show(_Page.missing)),
          ],
          step: 2,
          actions: [
            Text(
              t.detect,
              style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            gap(6),
            primary(t.link, selected == null ? null : confirm, Icons.link),
            gap(4),
          ],
        );
      case _Page.missing:
        return layout(
          [
            heading(t.missing),
            gap(16),
            checks(),
            gap(18),
            GitHubCard([
              GitHubTile(
                Icons.link,
                t.openSettings,
                t.changeAllowed,
                onTap: changeAccess,
              ),
            ]),
          ],
          title: t.repoAccess,
          actions: [
            primary(t.reload, refresh, Icons.refresh),
            gap(6),
            secondary(t.switchAccount, () => authenticate(), Icons.open_in_new),
          ],
        );
      case _Page.settings:
        return layout(
          [
            Align(alignment: Alignment.centerLeft, child: githubLogo(48)),
            gap(24),
            heading(t.onGitHub),
            gap(8),
            body(t.changeBody),
            gap(24),
            GitHubCard([
              GitHubTile(
                Icons.folder_outlined,
                'Repository access',
                t.selectAndSave,
              ),
              GitHubTile(Icons.refresh, t.returnApp, t.reauthorizeHint),
            ]),
            gap(24),
            hint(Icons.groups_outlined, t.approval),
          ],
          title: t.changeTitle,
          actions: [
            primary(
              t.apply,
              () => authenticate(renew: beforeSettings != _Page.missing),
              Icons.open_in_new,
            ),
            gap(6),
            cancel,
          ],
        );
      case _Page.manage:
        return layout([
          status(t.connected, connected: true),
          gap(10),
          summary(),
          gap(24),
          Text(t.manage, style: text.titleMedium),
          gap(10),
          GitHubCard([
            GitHubTile(
              Icons.refresh,
              t.update,
              t.updateHint,
              onTap: () => authenticate(renew: true),
              trailing: external,
            ),
            GitHubTile(
              Icons.shield_outlined,
              t.change,
              t.changeAllowed,
              onTap: changeAccess,
              trailing: external,
            ),
            GitHubTile(
              Icons.folder_outlined,
              t.another,
              t.pick,
              onTap: () => authenticate(),
            ),
          ], dividers: false),
          gap(24),
          secondary(t.noAccess, () => show(_Page.access), Icons.error_outline),
        ]);
      case _Page.access:
        return layout(
          [
            heading(t.accessHelp),
            gap(8),
            body(t.accessBody),
            gap(20),
            checks(),
          ],
          actions: [
            primary(t.openSettings, changeAccess, Icons.open_in_new),
            gap(6),
            secondary(t.renew, () => authenticate(renew: true), Icons.refresh),
          ],
        );
      case _Page.confirm:
        return layout(
          [
            heading(t.confirm),
            gap(20),
            GitHubNotice(t.authorized, t.checked),
            gap(20),
            summary(),
            gap(20),
            hint(Icons.link, t.same),
          ],
          actions: [primary(t.update, confirm, Icons.refresh), gap(6), cancel],
        );
      case _Page.done:
        return layout(
          [
            GitHubNotice(
              renewing ? t.updated : t.linked,
              renewing ? t.run : t.ready,
            ),
            gap(20),
            summary(),
          ],
          actions: [
            primary(
              renewing ? t.returnManage : t.open,
              () => show(_Page.manage),
            ),
            gap(6),
            secondary(t.done, close),
          ],
        );
    }
  }
}
