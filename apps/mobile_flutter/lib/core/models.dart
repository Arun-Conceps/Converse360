// Subset of apps/web/src/types/index.ts the mobile app reads. Field names match
// the database. Widen when a screen needs more.

/// QA-23: text that came from the database, made safe to draw. Some
/// Android system fonts (seen on ColorOS) draw the em dash U+2014 and the
/// horizontal bar U+2015 as a solid black block, so a campaign called
/// "Festive catalogue — all contacts" rendered with a bar in it. Removing
/// the dashes from the app's own strings (1.6.1) did not reach text people
/// typed. Applied when a model is read, display only: nothing here is
/// written back, and template sends use the template NAME, not its body.
///
/// 1.6.2 retest: the same fonts draw the en dash U+2013, the figure dash
/// U+2012 and the minus sign U+2212 as the same bar, so all five are
/// replaced. Flutter's own date-range picker hard-codes an en dash; that
/// one is handled with a bundled glyph font instead (`dashSafePicker`).
final _dashes = RegExp('[‒–—―−]');

String glyphSafe(String s) =>
    _dashes.hasMatch(s) ? s.replaceAll(_dashes, '-') : s;

String? glyphSafeOrNull(String? s) => s == null ? null : glyphSafe(s);

enum Channel { whatsapp, instagram, web }

Channel channelFrom(Object? v) => switch (v) {
      'instagram' => Channel.instagram,
      'web' => Channel.web,
      // A missing channel means WhatsApp: older realtime payloads omit it.
      _ => Channel.whatsapp,
    };

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;

class Contact {
  const Contact({
    required this.id,
    this.phone,
    this.igUsername,
    this.name,
    this.company,
    this.email,
    this.webVisitorId,
    this.source,
    this.createdAt,
  });
  final String id;
  final String? phone;
  final String? igUsername;
  final String? name;
  final String? company;
  final String? email;
  final String? webVisitorId;
  final String? source;
  final DateTime? createdAt;

  /// Where this person reaches us. A contact row carries no channel column,
  /// so it is read from which identity it holds: an Instagram handle, a web
  /// visitor id, else a phone (WhatsApp).
  Channel get channel => igUsername != null && igUsername!.isNotEmpty
      ? Channel.instagram
      : (webVisitorId != null && (phone == null || phone!.isEmpty))
          ? Channel.web
          : Channel.whatsapp;

  factory Contact.fromJson(Map<String, dynamic> j) => Contact(
        id: j['id'] as String,
        phone: j['phone'] as String?,
        igUsername: j['ig_username'] as String?,
        name: glyphSafeOrNull(j['name'] as String?),
        company: glyphSafeOrNull(j['company'] as String?),
        email: j['email'] as String?,
        webVisitorId: j['web_visitor_id'] as String?,
        source: j['source'] as String?,
        createdAt: _date(j['created_at']),
      );
}

class Conversation {
  const Conversation({
    required this.id,
    required this.status,
    required this.channel,
    required this.unreadCount,
    this.assignedAgentId,
    this.lastMessageText,
    this.lastMessageAt,
    this.lastInboundAt,
    this.contact,
    this.priority = 'normal',
    this.departmentId,
  });
  final String id;
  final String status; // open | pending | closed
  /// Migration 116: low | normal | high | urgent.
  final String priority;
  /// Migration 117: the team that owns the chat. Null = the shared queue.
  final String? departmentId;
  final Channel channel;
  final int unreadCount;
  final String? assignedAgentId;
  final String? lastMessageText;
  final DateTime? lastMessageAt;
  final DateTime? lastInboundAt;
  final Contact? contact;

  bool get isClosed => status == 'closed';

  factory Conversation.fromJson(Map<String, dynamic> j) => Conversation(
        id: j['id'] as String,
        status: (j['status'] as String?) ?? 'open',
        channel: channelFrom(j['channel']),
        unreadCount: (j['unread_count'] as num?)?.toInt() ?? 0,
        assignedAgentId: j['assigned_agent_id'] as String?,
        lastMessageText: glyphSafeOrNull(j['last_message_text'] as String?),
        lastMessageAt: _date(j['last_message_at']),
        lastInboundAt: _date(j['last_inbound_at']),
        priority: (j['priority'] as String?) ?? 'normal',
        departmentId: j['department_id'] as String?,
        contact: j['contact'] is Map<String, dynamic>
            ? Contact.fromJson(j['contact'] as Map<String, dynamic>)
            : null,
      );
}

class Message {
  const Message({
    required this.id,
    required this.senderType,
    required this.contentType,
    required this.status,
    required this.createdAt,
    this.contentText,
    this.templateName,
    this.mediaUrl,
  });
  final String id;
  final String senderType; // customer | agent | bot
  final String contentType;
  final String status; // sending | sent | delivered | read | failed
  final DateTime createdAt;
  final String? contentText;
  final String? templateName;

  /// Public https URL only; inbound Meta media may be an opaque id instead.
  final String? mediaUrl;

  bool get fromCustomer => senderType == 'customer';

  factory Message.fromJson(Map<String, dynamic> j) => Message(
        id: j['id'] as String,
        senderType: j['sender_type'] as String,
        contentType: (j['content_type'] as String?) ?? 'text',
        status: (j['status'] as String?) ?? 'sent',
        createdAt: DateTime.parse(j['created_at'] as String),
        contentText: glyphSafeOrNull(j['content_text'] as String?),
        templateName: j['template_name'] as String?,
        mediaUrl: j['media_url'] as String?,
      );
}

class Workspace {
  const Workspace({
    required this.id,
    required this.name,
    required this.role,
    this.planName,
    this.standing,
    this.subscriptionStatus,
  });
  final String id;
  final String name;
  final String role; // owner | admin | agent | viewer
  final String? planName;
  final String? standing; // good | grace | lapsed
  final String? subscriptionStatus;

  factory Workspace.fromJson(Map<String, dynamic> j) => Workspace(
        id: j['id'] as String,
        name: j['name'] as String,
        role: (j['role'] as String?) ?? 'agent',
        planName: j['plan_name'] as String?,
        standing: j['standing'] as String?,
        subscriptionStatus: j['subscription_status'] as String?,
      );
}
