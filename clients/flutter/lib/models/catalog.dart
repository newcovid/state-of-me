import '../generated/contracts.dart';

class CatalogGroupMeta {
  const CatalogGroupMeta({
    required this.id,
    required this.label,
    required this.order,
    this.category,
    this.categoryLabel,
  });

  final String id;
  final String label;
  final int order;
  final String? category;
  final String? categoryLabel;

  factory CatalogGroupMeta.fromMap(Map<String, Object?> map) {
    return CatalogGroupMeta(
      id: map['id'] as String? ?? '',
      label: map['label'] as String? ?? '',
      order: (map['order'] as num?)?.toInt() ?? 0,
      category: map['category'] as String?,
      categoryLabel: map['category_label'] as String?,
    );
  }
}

class CatalogFieldMeta {
  const CatalogFieldMeta({
    required this.key,
    required this.group,
    required this.label,
    required this.description,
    required this.unit,
    required this.format,
    required this.privacyTier,
    required this.platforms,
    required this.scopeEligible,
  });

  final String key;
  final String group;
  final String label;
  final String description;
  final String unit;
  final String format;
  final String privacyTier;
  final List<String> platforms;
  final bool scopeEligible;

  factory CatalogFieldMeta.fromMap(Map<String, Object?> map) {
    final rawPlatforms = map['platforms'] as List<Object?>? ?? const [];
    return CatalogFieldMeta(
      key: map['key'] as String? ?? '',
      group: map['group'] as String? ?? '',
      label: map['label'] as String? ?? '',
      description: map['description'] as String? ?? '',
      unit: map['unit'] as String? ?? '',
      format: map['format'] as String? ?? 'string',
      privacyTier: map['privacy_tier'] as String? ?? 'standard',
      platforms: rawPlatforms.whereType<String>().toList(growable: false),
      scopeEligible: map['scope_eligible'] as bool? ?? true,
    );
  }
}

class CatalogData {
  CatalogData._();

  static final List<CatalogGroupMeta> groups = () {
    final list = catalogGroups
        .map(CatalogGroupMeta.fromMap)
        .toList(growable: false);
    final sorted = [...list]..sort((a, b) => a.order.compareTo(b.order));
    return sorted;
  }();

  static final List<CatalogFieldMeta> fields = catalogFields
      .map(CatalogFieldMeta.fromMap)
      .toList(growable: false);

  static final List<CatalogFieldMeta> scopeEligibleFields = fields
      .where((field) => field.scopeEligible)
      .toList(growable: false);

  static final Map<String, List<CatalogFieldMeta>> groupedScopeFields = () {
    final byGroup = <String, List<CatalogFieldMeta>>{};
    for (final field in scopeEligibleFields) {
      byGroup.putIfAbsent(field.group, () => <CatalogFieldMeta>[]).add(field);
    }
    return byGroup;
  }();

  static List<CatalogGroupMeta> get scopeGroups {
    return groups
        .where((g) => (groupedScopeFields[g.id]?.isNotEmpty ?? false))
        .toList(growable: false);
  }

  static String labelForField(String key) {
    return fieldLabels[key] ??
        leafLabels[key.split('.').last] ??
        key;
  }

  static String labelForGroup(String id) {
    return groupLabels[id] ?? id;
  }
}
