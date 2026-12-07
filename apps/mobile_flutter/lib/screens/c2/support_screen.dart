import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme.dart';
import '../../state/auth.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';
import 'plan_screen.dart';

const supportEmail = 'support@converse360.in';
const appVersion = '1.1.0';

const _categories = [
  'Meta / WhatsApp',
  'Campaigns',
  'Inbox',
  'Billing',
  'AI credits',
  'CRM / API',
];

/// Expert support. There is no customer-facing ticket API yet, so a request
/// is an email to support carrying SAFE context only: workspace, role
/// and app version. Never a token, password or OTP (handoff section 11).
class SupportScreen extends ConsumerStatefulWidget {
  const SupportScreen({super.key});
  @override
  ConsumerState<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends ConsumerState<SupportScreen> {
  String _category = _categories.first;
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final a = ref.read(authProvider);
    final body = '${_text.text.trim()}\n\n'
        '---\n'
        'Workspace: ${a.workspace?.name ?? '-'} (${a.accountId ?? '-'})\n'
        'Role: ${a.workspace?.role ?? '-'}\n'
        'App: Converse360 mobile $appVersion';
    final uri = Uri(
      scheme: 'mailto',
      path: supportEmail,
      query: 'subject=${Uri.encodeComponent('[$_category] Support request')}'
          '&body=${Uri.encodeComponent(body)}',
    );
    if (!await launchUrl(uri) && mounted) {
      toast(context, 'No email app found. Write to $supportEmail');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Expert support')),
        body: TabPage(children: [
          const HeroCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Headline('Expert help,\nright where you are.'),
              SizedBox(height: 6),
              Text(
                  'Onboarding guidance, campaign troubleshooting and account health diagnostics.',
                  style: TextStyle(color: C.muted, fontSize: 12)),
            ]),
          ),
          const SizedBox(height: 18),
          SoftCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
              const Text('Request expert help',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Issue category'),
                items: [
                  for (final c in _categories)
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: (v) => setState(() => _category = v ?? _category),
              ),
              TextField(
                controller: _text,
                minLines: 3,
                maxLines: 6,
                decoration:
                    const InputDecoration(labelText: 'Describe the issue'),
              ),
              const Callout(
                  'Your workspace, role and app version are attached. Never send '
                  'passwords, OTPs or access tokens.'),
              FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: C.accent,
                    minimumSize: const Size.fromHeight(kHit)),
                onPressed: _send,
                child: const Text('Send request'),
              ),
            ]),
          ),
          const SectionLabel('Help & guides'),
          MenuGroup([
            MenuRow(
                icon: Icons.menu_book_outlined,
                title: 'WhatsApp onboarding',
                subtitle: 'Connect a new or existing number',
                onTap: () => openWeb('/onboarding')),
            MenuRow(
                icon: Icons.campaign_outlined,
                title: 'Campaign setup',
                subtitle: 'Templates, audiences and opt-outs',
                onTap: () => openWeb('/channels/whatsapp/broadcasts')),
            MenuRow(
                icon: Icons.code,
                title: 'API keys & developer docs',
                subtitle: 'Public REST API for your systems',
                onTap: () => openWeb('/settings?tab=api')),
          ]),
        ]),
      );
}
