import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/inbox_logic.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../state/contact_detail.dart';
import '../state/data_more.dart';
import '../ui/widgets.dart';

const _noteBg = Color(0xFFFBEFC9);
const _noteFg = Color(0xFF6B4A00);

/// Who this person is and where they came from: avatar with the channel
/// badge, quick actions, details and the team's notes.
class ContactScreen extends ConsumerWidget {
  const ContactScreen({super.key, required this.contactId});
  final String contactId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(contactDetailProvider(contactId));
    final notes = ref.watch(contactNotesProvider(contactId)).value ?? const [];
    final members = ref.watch(membersProvider).value ?? const [];
    final nameOf = {
      for (final m in members) m.userId: m.fullName ?? m.email ?? 'Teammate'
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Contact')),
      body: d.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => EmptyState('Could not load contact', hint: '$e'),
        data: (x) {
          final c = x.contact;
          final name = contactName(c);
          final ch = x.channel ?? c.channel;
          final phone = (c.phone ?? '').trim();
          final email = (c.email ?? '').trim();
          final ig = (c.igUsername ?? '').trim();
          final date = DateFormat('d MMM yyyy');
          Future<void> open(String url) =>
              launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
          final channelUrl = switch (ch) {
            Channel.whatsapp when phone.isNotEmpty =>
              'https://wa.me/${phone.replaceAll(RegExp(r'\D'), '')}',
            Channel.instagram when ig.isNotEmpty =>
              'https://instagram.com/$ig',
            _ => null,
          };
          return ListView(
            padding: EdgeInsets.fromLTRB(
                16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              Center(child: AppAvatar(name, size: 108, channel: ch)),
              const SizedBox(height: 14),
              Text(name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w800)),
              if (ig.isNotEmpty || phone.isNotEmpty)
                Text(ig.isNotEmpty ? '@$ig' : phone,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: ig.isNotEmpty
                            ? const Color(0xFFE1306C)
                            : C.muted,
                        fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: C.surface,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: C.line),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                    ChannelLogo(ch, size: 18),
                    Text(channelName(ch),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
              const SizedBox(height: 18),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                _Action(Icons.chat_bubble_outline, 'Message',
                    x.conversationId == null
                        ? null
                        : () => context.push('/chat/${x.conversationId}')),
                _Action(Icons.call_outlined, 'Call',
                    phone.isEmpty ? null : () => open('tel:$phone')),
                _Action(Icons.mail_outline, 'Email',
                    email.isEmpty ? null : () => open('mailto:$email')),
                _Action(null, channelName(ch),
                    channelUrl == null ? null : () => open(channelUrl),
                    logo: ch),
              ]),
              const SizedBox(height: 18),
              _Card(title: 'Details', children: [
                if (phone.isNotEmpty)
                  _Detail(Icons.call_outlined, phone, 'Phone'),
                if (email.isNotEmpty)
                  _Detail(Icons.mail_outline, email, 'Email'),
                if (ig.isNotEmpty)
                  _Detail(null, '@$ig', 'Instagram',
                      logo: Channel.instagram),
                if ((c.company ?? '').isNotEmpty)
                  _Detail(Icons.business_outlined, c.company!, 'Company'),
                if ((c.source ?? '').isNotEmpty && c.source != 'unknown')
                  _Detail(Icons.source_outlined, c.source!, 'Source'),
                if (c.createdAt != null)
                  _Detail(Icons.schedule, date.format(c.createdAt!.toLocal()),
                      'Customer since'),
                if (x.lastMessageAt != null)
                  _Detail(Icons.visibility_outlined,
                      date.format(x.lastMessageAt!.toLocal()), 'Last message'),
              ]),
              const SizedBox(height: 14),
              _Card(title: 'Notes', children: [
                if (notes.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('No notes yet. Add one from the chat.',
                        style: TextStyle(color: C.muted)),
                  )
                else
                  for (final n in notes.reversed)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                          color: _noteBg,
                          borderRadius: BorderRadius.circular(12)),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(n.text, style: const TextStyle(color: _noteFg)),
                            Text(
                                '${nameOf[n.userId] ?? 'Teammate'} · ${DateFormat.MMMd().add_jm().format(n.createdAt.toLocal())}',
                                style: const TextStyle(
                                    fontSize: 10.5, color: _noteFg)),
                          ]),
                    ),
              ]),
            ],
          );
        },
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action(this.icon, this.label, this.onTap, {this.logo});
  final IconData? icon;
  final String label;
  final VoidCallback? onTap;
  final Channel? logo;
  @override
  Widget build(BuildContext context) {
    final on = onTap != null;
    return Opacity(
      opacity: on ? 1 : 0.4,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(spacing: 6, children: [
            Container(
              width: 58,
              height: 58,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: C.surface,
                shape: BoxShape.circle,
                border: Border.all(color: C.line),
              ),
              child: logo != null
                  ? ChannelLogo(logo!, size: 28)
                  : Icon(icon, color: C.accent, size: 25),
            ),
            Text(label,
                style: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
        decoration: cardDecoration(radius: 22),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title.toUpperCase(),
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                  color: C.muted)),
          const SizedBox(height: 6),
          ...children,
        ]),
      );
}

class _Detail extends StatelessWidget {
  const _Detail(this.icon, this.value, this.label, {this.logo});
  final IconData? icon;
  final String value;
  final String label;
  final Channel? logo;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(spacing: 14, children: [
          SizedBox(
            width: 28,
            child: logo != null
                ? ChannelLogo(logo!, size: 26)
                : Icon(icon, color: C.muted, size: 24),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(value,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
              Text(label,
                  style: TextStyle(color: C.muted, fontSize: 12.5)),
            ]),
          ),
        ]),
      );
}
