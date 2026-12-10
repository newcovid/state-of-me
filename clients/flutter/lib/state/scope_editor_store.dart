import 'package:flutter/foundation.dart';

import '../bridge/collector_bridge.dart';
import '../models/collector_state.dart';

@immutable
class ScopeDraft {
  const ScopeDraft({
    required this.target,
    required this.accountIdentity,
    required this.fields,
    required this.baseline,
    required this.revision,
  });

  final String target;
  final String accountIdentity;
  final Set<String> fields;
  final Set<String> baseline;
  final int revision;

  bool get isPublic => target == 'public';
  bool get isDirty => !setEquals(fields, baseline);

  ScopeDraft copyWith({
    Set<String>? fields,
    Set<String>? baseline,
    int? revision,
  }) {
    return ScopeDraft(
      target: target,
      accountIdentity: accountIdentity,
      fields: fields ?? this.fields,
      baseline: baseline ?? this.baseline,
      revision: revision ?? this.revision,
    );
  }
}

class ScopeEditorStore extends ChangeNotifier {
  ScopeDraft? _draft;
  bool _hasConflict = false;
  bool _remoteAhead = false;
  bool _saving = false;
  String? _errorMessage;

  ScopeDraft? get draft => _draft;
  bool get hasConflict => _hasConflict;
  bool get remoteAhead => _remoteAhead;
  bool get saving => _saving;
  String? get errorMessage => _errorMessage;
  bool get hasDirtyDraft => _draft?.isDirty ?? false;

  /// Begins editing [target] (`'public'` or group id).
  /// When [replaceDraft] is false and an unsaved dirty draft exists for the
  /// same account, the unsaved local draft and its [revision] are preserved.
  bool beginEdit({
    required String target,
    required String accountIdentity,
    required Set<String> baseline,
    required int revision,
    bool replaceDraft = false,
  }) {
    final existing = _draft;
    if (existing != null && !replaceDraft) {
      if (existing.accountIdentity == accountIdentity && existing.isDirty) {
        return existing.target == target;
      }
    }
    _draft = ScopeDraft(
      target: target,
      accountIdentity: accountIdentity,
      fields: Set<String>.from(baseline),
      baseline: Set<String>.from(baseline),
      revision: revision,
    );
    _hasConflict = false;
    _remoteAhead = false;
    _errorMessage = null;
    notifyListeners();
    return true;
  }

  /// Syncs remote profile updates without clobbering dirty local edits.
  void syncRemoteProfile(AccountProfile? profile, String accountIdentity) {
    final existing = _draft;
    if (existing == null) return;
    if (profile == null || existing.accountIdentity != accountIdentity) {
      _draft = null;
      _hasConflict = false;
      _remoteAhead = false;
      _errorMessage = null;
      notifyListeners();
      return;
    }

    final remoteFields =
        existing.isPublic
            ? profile.publicFields
            : (profile.groupScopes[existing.target] ?? const <String>{});

    if (existing.isDirty) {
      final ahead = profile.scopeRevision != existing.revision;
      if (ahead != _remoteAhead) {
        _remoteAhead = ahead;
        notifyListeners();
      }
      return;
    }

    _draft = existing.copyWith(
      fields: Set<String>.from(remoteFields),
      baseline: Set<String>.from(remoteFields),
      revision: profile.scopeRevision,
    );
    _remoteAhead = false;
    notifyListeners();
  }

  void toggleField(String key, bool selected) {
    final current = _draft;
    if (current == null) return;
    final next = Set<String>.from(current.fields);
    if (selected) {
      next.add(key);
    } else {
      next.remove(key);
    }
    _draft = current.copyWith(fields: next);
    _errorMessage = null;
    notifyListeners();
  }

  void selectAll(Iterable<String> keys) {
    final current = _draft;
    if (current == null) return;
    _draft = current.copyWith(fields: keys.toSet());
    _errorMessage = null;
    notifyListeners();
  }

  void clearAll() {
    final current = _draft;
    if (current == null) return;
    _draft = current.copyWith(fields: <String>{});
    _errorMessage = null;
    notifyListeners();
  }

  Future<bool> save(CollectorBridge bridge, {String? endpoint}) async {
    final current = _draft;
    if (current == null || _saving) return false;
    _saving = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final sorted = current.fields.toList()..sort();
      final body = <String, dynamic>{
        'fields': sorted,
        'expected_revision': current.revision,
        if (!current.isPublic) 'group_id': current.target,
      };
      final path =
          current.isPublic ? '/v1/accounts/public' : '/v1/accounts/groups/scope';
      await bridge.accountRequest(
        endpoint: endpoint,
        path: path,
        body: body,
        authenticated: true,
      );
      _draft = null;
      _hasConflict = false;
      _remoteAhead = false;
      return true;
    } on BridgeException catch (e) {
      if (e.isConflict) {
        _hasConflict = true;
      }
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _saving = false;
      notifyListeners();
    }
  }

  void reloadFromProfile(AccountProfile profile, String accountIdentity) {
    final target = _draft?.target ?? 'public';
    final baseline =
        target == 'public'
            ? profile.publicFields
            : (profile.groupScopes[target] ?? const <String>{});
    beginEdit(
      target: target,
      accountIdentity: accountIdentity,
      baseline: baseline,
      revision: profile.scopeRevision,
      replaceDraft: true,
    );
  }

  void discardDraft() {
    _draft = null;
    _hasConflict = false;
    _remoteAhead = false;
    _errorMessage = null;
    notifyListeners();
  }
}
