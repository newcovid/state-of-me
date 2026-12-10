import 'package:flutter_test/flutter_test.dart';
import 'package:state_of_me/bridge/mock_collector_bridge.dart';
import 'package:state_of_me/models/collector_state.dart';
import 'package:state_of_me/state/scope_editor_store.dart';

void main() {
  group('ScopeEditorStore', () {
    test('preserves dirty draft across remote refreshes', () {
      final store = ScopeEditorStore();
      store.beginEdit(
        target: 'public',
        accountIdentity: 'https://example.test|alice',
        baseline: {'app'},
        revision: 3,
      );
      store.toggleField('music.title', true);
      expect(store.hasDirtyDraft, isTrue);

      // Remote profile advances to revision 4; dirty draft must stay intact.
      const remoteUpdated = AccountProfile(
        name: 'alice',
        scopeRevision: 4,
        publicFields: {'app', 'device_state.battery_percent'},
        groups: [],
        groupScopes: {},
        qq: [],
        pending: [],
        devices: [],
      );
      store.syncRemoteProfile(remoteUpdated, 'https://example.test|alice');

      expect(store.draft, isNotNull);
      expect(store.draft!.fields, {'app', 'music.title'});
      expect(store.draft!.revision, 3);
      expect(store.remoteAhead, isTrue);

      // Clean draft (non-dirty) silently picks up latest remote baseline/revision.
      store.beginEdit(
        target: 'public',
        accountIdentity: 'https://example.test|alice',
        baseline: {'app'},
        revision: 4,
        replaceDraft: true,
      );
      expect(store.hasDirtyDraft, isFalse);
      store.syncRemoteProfile(
        const AccountProfile(
          name: 'alice',
          scopeRevision: 5,
          publicFields: {'app', 'network.connected'},
          groups: [],
          groupScopes: {},
          qq: [],
          pending: [],
          devices: [],
        ),
        'https://example.test|alice',
      );
      expect(store.draft!.revision, 5);
      expect(store.draft!.fields, {'app', 'network.connected'});
    });

    test('handles HTTP 409 conflict without losing draft edits', () async {
      final bridge = MockCollectorBridge();
      addTearDown(bridge.dispose);
      bridge.nextScopeConflict = true;

      final store = ScopeEditorStore();
      store.beginEdit(
        target: 'public',
        accountIdentity: 'https://status.example.test|alice',
        baseline: {'app'},
        revision: 3,
      );
      store.toggleField('music.title', true);

      final ok = await store.save(bridge);
      expect(ok, isFalse);
      expect(store.hasConflict, isTrue);
      expect(store.draft, isNotNull);
      expect(store.draft!.fields, {'app', 'music.title'});
      expect(store.draft!.revision, 3);

      // Explicit reload replaces draft and clears conflict.
      store.reloadFromProfile(
        const AccountProfile(
          name: 'alice',
          scopeRevision: 4,
          publicFields: {'app', 'device_state.battery_percent'},
          groups: [],
          groupScopes: {},
          qq: [],
          pending: [],
          devices: [],
        ),
        'https://status.example.test|alice',
      );
      expect(store.hasConflict, isFalse);
      expect(store.draft!.revision, 4);
      expect(store.draft!.fields, {'app', 'device_state.battery_percent'});

      // Next save succeeds against revision 4.
      bridge.setProfile(
        const AccountProfile(
          name: 'alice',
          scopeRevision: 4,
          publicFields: {'app', 'device_state.battery_percent'},
          groups: [],
          groupScopes: {},
          qq: [],
          pending: [],
          devices: [],
        ),
      );
      store.toggleField('music.artist', true);
      final saved = await store.save(bridge);
      expect(saved, isTrue);
      expect(store.draft, isNull);
    });

    test('resets draft when account identity changes', () {
      final store = ScopeEditorStore();
      store.beginEdit(
        target: '10001',
        accountIdentity: 'https://a.test|alice',
        baseline: {'app'},
        revision: 1,
      );
      store.toggleField('music.title', true);
      store.syncRemoteProfile(null, 'https://b.test|bob');
      expect(store.draft, isNull);
    });
  });
}
