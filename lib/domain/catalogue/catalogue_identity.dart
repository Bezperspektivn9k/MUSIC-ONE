/// Stable identity primitives shared by catalogue providers.
library;

/// A provider-specific identity is never interchangeable with another provider's ID.
class CatalogueEntityIdentity {
  final String entityType;
  final String source;
  final String sourceId;
  final String? musicBrainzId;

  const CatalogueEntityIdentity({
    required this.entityType,
    required this.source,
    required this.sourceId,
    this.musicBrainzId,
  });

  String get key {
    final mbid = musicBrainzId?.trim() ?? '';
    if (mbid.isNotEmpty) return '$entityType:musicbrainz:$mbid';
    return '$entityType:$source:${sourceId.trim()}';
  }

  bool matches(CatalogueEntityIdentity other) {
    if (entityType != other.entityType) return false;
    final mbid = musicBrainzId?.trim() ?? '';
    final otherMbid = other.musicBrainzId?.trim() ?? '';
    if (mbid.isNotEmpty && otherMbid.isNotEmpty) return mbid == otherMbid;
    return source == other.source && sourceId.trim() == other.sourceId.trim();
  }
}

/// Conservative identity registry. Names are deliberately not used to merge
/// artists: homonyms and aliases must be verified before they share an identity.
class CatalogueIdentityRegistry {
  final Map<String, CatalogueEntityIdentity> _identities = {};

  CatalogueEntityIdentity register(CatalogueEntityIdentity identity) {
    final existing = _identities.values.where(identity.matches).firstOrNull;
    var resolved = existing ?? identity;
    final incomingMbid = identity.musicBrainzId?.trim() ?? '';
    final existingMbid = existing?.musicBrainzId?.trim() ?? '';
    if (existing != null && existingMbid.isEmpty && incomingMbid.isNotEmpty) {
      _identities.remove(existing.key);
      resolved = identity;
    }
    _identities[resolved.key] = resolved;
    return resolved;
  }

  CatalogueEntityIdentity? find(CatalogueEntityIdentity identity) =>
      _identities.values.where(identity.matches).firstOrNull;

  List<CatalogueEntityIdentity> get values =>
      List.unmodifiable(_identities.values);
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
