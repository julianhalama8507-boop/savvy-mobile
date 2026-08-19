/// Dart models mirroring the backend schemas `HouseholdOut`,
/// `HouseholdMemberOut` and the ownership pair carried by every ownable row
/// (`owner_id` / `owner_name` / `visibility_tag`).
///
/// Backend contract (`savvy/api/v1/routers/household.py`):
///  * `GET   /household/{ws}`                     -> [Household]
///  * `PATCH /household/{ws}`                     <- `{mode}`
///  * `POST  /household/{ws}/members`             <- `{name, link_user_id?}`
///  * `PATCH /household/{ws}/members/{member_id}` <- `{name?, is_active?}`
library;

double _asDouble(dynamic v) => v == null ? 0 : (v as num).toDouble();
int _asInt(dynamic v) => v == null ? 0 : (v as num).toInt();

/// Whether the workspace is used by one person or by a shared household.
///
/// Drives whether the ownership UI is shown at all: in [single] mode every
/// item trivially belongs to the only member, so owner badges and the owner
/// picker would be pure noise.
enum HouseholdMode {
  single('single', 'Einzelhaushalt'),
  shared('shared', 'WG / Gemeinsamer Haushalt');

  const HouseholdMode(this.apiValue, this.label);

  final String apiValue;
  final String label;

  bool get isShared => this == HouseholdMode.shared;

  static HouseholdMode fromApi(String? value) => HouseholdMode.values.firstWhere(
        (m) => m.apiValue == value,
        orElse: () => HouseholdMode.single,
      );
}

/// How an item is shared inside the household. Mirrors `visibility_tag`.
enum ItemVisibility {
  household('household', 'Gemeinsam'),
  private('private', 'Privat');

  const ItemVisibility(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static ItemVisibility fromApi(String? value) =>
      ItemVisibility.values.firstWhere(
        (v) => v.apiValue == value,
        orElse: () => ItemVisibility.household,
      );
}

/// The ownership pair every fridge item and list entry carries.
///
/// `ownerId == null` means the item belongs to the household as a whole
/// (bought from the shared pot) — that is a first-class state, not "unknown".
class ItemOwnership {
  const ItemOwnership({
    this.ownerId,
    this.ownerName,
    this.visibility = ItemVisibility.household,
  });

  final int? ownerId;
  final String? ownerName;
  final ItemVisibility visibility;

  bool get isHouseholdOwned => ownerId == null;

  bool isMine(int currentUserId) => ownerId == currentUserId;

  bool get isPrivate => visibility == ItemVisibility.private;

  /// Badge text for a tile: "Haushalt" / "Ich" / the flatmate's name.
  String label(int currentUserId) {
    if (isHouseholdOwned) return 'Haushalt';
    if (isMine(currentUserId)) return 'Ich';
    return ownerName ?? 'Mitbewohner:in';
  }

  factory ItemOwnership.fromJson(Map<String, dynamic> json) => ItemOwnership(
        ownerId: json['owner_id'] == null ? null : _asInt(json['owner_id']),
        ownerName: json['owner_name'] as String?,
        visibility: ItemVisibility.fromApi(json['visibility_tag'] as String?),
      );

  /// Request fragment for create/update bodies.
  ///
  /// The wire format has three states and `owner_id` alone cannot express
  /// them, so household ownership is sent as an explicit flag — exactly what
  /// `api/v1/deps.resolve_owner` expects on the other side.
  Map<String, dynamic> toRequestJson() => {
        if (isHouseholdOwned) 'household_owned': true,
        if (!isHouseholdOwned) 'owner_id': ownerId,
        'visibility_tag': visibility.apiValue,
      };

  ItemOwnership copyWith({
    int? ownerId,
    bool clearOwner = false,
    String? ownerName,
    ItemVisibility? visibility,
  }) =>
      ItemOwnership(
        ownerId: clearOwner ? null : (ownerId ?? this.ownerId),
        ownerName: clearOwner ? null : (ownerName ?? this.ownerName),
        visibility: visibility ?? this.visibility,
      );
}

/// Mirrors `HouseholdMemberOut`.
class HouseholdMember {
  const HouseholdMember({
    required this.id,
    required this.userId,
    required this.name,
    required this.isActive,
    required this.balance,
    required this.isMe,
  });

  /// `WorkspaceMember.id` — a UUID string, the id the ledger settles
  /// against. Matches `LedgerEntry.fromMemberId`/`toMemberId`.
  final String id;

  /// Linked account, or `null` for a flatmate without their own login yet.
  final int? userId;

  final String name;
  final bool isActive;

  /// Positive: the household owes them. Negative: they owe the household.
  final double balance;
  final bool isMe;

  bool get canOwnItems => userId != null;

  factory HouseholdMember.fromJson(Map<String, dynamic> json) =>
      HouseholdMember(
        id: json['id'] as String? ?? '',
        userId: json['user_id'] == null ? null : _asInt(json['user_id']),
        name: json['name'] as String? ?? '',
        isActive: json['is_active'] as bool? ?? true,
        balance: _asDouble(json['balance']),
        isMe: json['is_me'] as bool? ?? false,
      );
}

/// Mirrors `HouseholdOut`.
class Household {
  const Household({
    required this.workspaceId,
    required this.mode,
    required this.currentUserId,
    required this.currentMemberId,
    required this.members,
  });

  final String workspaceId;
  final HouseholdMode mode;
  final int currentUserId;

  /// `WorkspaceMember.id` — a UUID string. Matches
  /// `LedgerStatus.currentMemberId`.
  final String currentMemberId;
  final List<HouseholdMember> members;

  bool get isShared => mode.isShared;

  List<HouseholdMember> get activeMembers =>
      members.where((m) => m.isActive).toList(growable: false);

  /// Members that can be picked as an item owner (they need an account, so
  /// the backend can store `owner_id`).
  List<HouseholdMember> get ownerCandidates =>
      activeMembers.where((m) => m.canOwnItems).toList(growable: false);

  String? nameForUserId(int? userId) {
    if (userId == null) return null;
    for (final m in members) {
      if (m.userId == userId) return m.name;
    }
    return null;
  }

  /// Fallback used before the first successful fetch, so the ownership UI
  /// degrades to "single user" instead of throwing.
  static Household soloFallback(String workspaceId, int userId) => Household(
        workspaceId: workspaceId,
        mode: HouseholdMode.single,
        currentUserId: userId,
        currentMemberId: '',
        members: const [],
      );

  factory Household.fromJson(Map<String, dynamic> json) => Household(
        workspaceId: json['workspace_id'] as String? ?? '',
        mode: HouseholdMode.fromApi(json['mode'] as String?),
        currentUserId: _asInt(json['current_user_id']),
        currentMemberId: json['current_member_id'] as String? ?? '',
        members: (json['members'] as List<dynamic>? ?? const [])
            .map((m) => HouseholdMember.fromJson(m as Map<String, dynamic>))
            .toList(),
      );
}
