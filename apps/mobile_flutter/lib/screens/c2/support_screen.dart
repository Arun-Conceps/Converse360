import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/theme.dart';
import '../../state/auth.dart';
import '../../state/data_ops.dart';
import '../../core/config.dart';
import '../../ui/c2.dart';
import '../../ui/widgets.dart';
import 'plan_screen.dart';

const supportEmail = 'support@converse360.in';

/// Expert support: a ticket filed here lands in the Converse360 support desk
/// (the admin panel) with its response clock already running. Context sent
/// is SAFE only — app version, platform, screen. Never a token, password
/// or OTP (handoff section 11); the API whitelists those three keys.
class SupportScreen extends ConsumerWidget {
  const SupportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tickets = ref.watch(ticketsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Expert support')),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: C.accent,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('New request'),
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => const NewTicketScreen())),
      ),
      body: TabPage(
        onRefresh: () => ref.refresh(ticketsProvider.future),
        children: [
          HeroCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Headline('Expert help,\nright where you are.'),
              SizedBox(height: 6),
              Text(
                  'Onboarding guidance, campaign troubleshooting and account health '
                  'diagnostics. Every request gets a ticket number and a response time.',
                  style: TextStyle(color: C.muted, fontSize: 12)),
            ]),
          ),
          const SectionLabel('Your workspace’s requests'),
          AsyncSection(
            tickets,
            onRetry: () => ref.invalidate(ticketsProvider),
            data: (l) => l.isEmpty
                ? const EmptyState('No support requests yet')
                : MenuGroup([
                    for (final t in l)
                      MenuRow(
                        icon: t.isOpen
                            ? Icons.support_agent
                            : Icons.check_circle_outline,
                        title: '#${t.number} · ${t.subject}',
                        subtitle:
                            '${ticketStatusLabel(t.status)} · ${ticketCategories[t.category] ?? t.category} · ${fmtDate(t.createdAt)}',
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => TicketScreen(t.number))),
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
            const MenuRow(
                icon: Icons.mail_outline,
                title: 'Email support',
                subtitle: supportEmail),
          ]),
          const SizedBox(height: 70),
        ],
      ),
    );
  }
}

class NewTicketScreen extends ConsumerStatefulWidget {
  const NewTicketScreen({super.key, this.screen});
  final String? screen;
  @override
  ConsumerState<NewTicketScreen> createState() => _NewTicketScreenState();
}

class _NewTicketScreenState extends ConsumerState<NewTicketScreen> {
  String _category = 'meta_channel';
  String _severity = 'normal';
  final _subject = TextEditingController();
  final _text = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _subject.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_subject.text.trim().isEmpty) {
      toast(context, 'Add a short subject');
      return;
    }
    setState(() => _busy = true);
    try {
      final n = await createTicket(
        ref.read(apiProvider),
        subject: _subject.text.trim(),
        description: _text.text.trim(),
        category: _category,
        severity: _severity,
        context: {
          'app_version': Config.appVersion,
          'platform': Platform.isIOS ? 'ios' : 'android',
          if (widget.screen != null) 'screen': widget.screen!,
        },
      );
      ref.invalidate(ticketsProvider);
      if (!mounted) return;
      toast(context, 'Request #$n sent to support');
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'Could not reach the server');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('New support request')),
        body: TabPage(children: [
          SoftCard(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: _category,
                    decoration: const InputDecoration(labelText: 'What is it about?'),
                    items: [
                      for (final e in ticketCategories.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() => _category = v ?? _category),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: _severity,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'How urgent?'),
                    items: [
                      for (final e in ticketSeverities.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() => _severity = v ?? _severity),
                  ),
                  TextField(
                    controller: _subject,
                    maxLength: 200,
                    decoration: const InputDecoration(labelText: 'Subject'),
                  ),
                  TextField(
                    controller: _text,
                    minLines: 4,
                    maxLines: 8,
                    decoration: const InputDecoration(
                        labelText: 'What happened? What did you expect?'),
                  ),
                  const Callout(
                      'Your workspace, app version and phone type are attached. '
                      'Never send passwords, OTPs or access tokens.'),
                  FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: C.accent,
                        minimumSize: const Size.fromHeight(kHit)),
                    onPressed: _busy ? null : _send,
                    child: Text(_busy ? 'Sending…' : 'Send request'),
                  ),
                ]),
          ),
        ]),
      );
}

class TicketScreen extends ConsumerStatefulWidget {
  const TicketScreen(this.number, {super.key});
  final int number;
  @override
  ConsumerState<TicketScreen> createState() => _TicketScreenState();
}

class _TicketScreenState extends ConsumerState<TicketScreen> {
  final _reply = TextEditingController();

  /// QA-24 (1.6.2 retest): the "Type a reply first" toast was not seen —
  /// the button only moved focus. The reason now sits ON the field, which
  /// is visible wherever this screen is shown.
  String? _replyError;
  bool _busy = false;

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _reply.text.trim();
    if (text.isEmpty) {
      setState(() => _replyError = 'Type a reply first.');
      return;
    }
    setState(() => _busy = true);
    try {
      await commentOnTicket(ref.read(apiProvider), widget.number, text);
      _reply.clear();
      ref.invalidate(ticketDetailProvider(widget.number));
      ref.invalidate(ticketsProvider);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _due(DateTime? due, DateTime? met) {
    if (met != null) return 'Met ${fmtDate(met)}';
    if (due == null) return kNoValue;
    if (due.isBefore(DateTime.now())) return 'Overdue since ${fmtDate(due)}';
    return 'By ${fmtDate(due)}';
  }

  @override
  Widget build(BuildContext context) {
    final d = ref.watch(ticketDetailProvider(widget.number));
    return Scaffold(
      appBar: AppBar(title: Text('Request #${widget.number}')),
      body: TabPage(
        onRefresh: () => ref.refresh(ticketDetailProvider(widget.number).future),
        children: [
          AsyncSection(
            d,
            onRetry: () => ref.invalidate(ticketDetailProvider(widget.number)),
            data: (x) {
              final t = x.ticket;
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SoftCard(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 8,
                          children: [
                            Text(t.subject,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 17)),
                            StatusChip(t.status),
                            KeyValueRow('Category',
                                ticketCategories[t.category] ?? t.category),
                            KeyValueRow('Urgency', ticketSeverityLabel(t.severity)),
                            KeyValueRow('First response',
                                _due(t.firstResponseDueAt, t.firstRespondedAt)),
                            KeyValueRow('Resolution',
                                _due(t.resolutionDueAt, t.resolvedAt)),
                            if (t.resolution != null && t.resolution!.isNotEmpty)
                              Callout('Resolution: ${t.resolution}',
                                  icon: Icons.check_circle_outline),
                          ]),
                    ),
                    const SectionLabel('Timeline'),
                    for (final e in x.events)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SoftCard(
                          padding: 12,
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 4,
                              children: [
                                Text(
                                    switch (e.kind) {
                                      'created' => 'Request opened',
                                      'status' =>
                                        'Status: ${ticketStatusLabel(e.toValue ?? '')}',
                                      'resolution' => 'Resolved',
                                      _ => e.by,
                                    },
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700)),
                                if (e.body != null && e.body!.isNotEmpty)
                                  Text(e.body!),
                                Text(fmtDate(e.at),
                                    style: TextStyle(
                                        color: C.muted, fontSize: 11)),
                              ]),
                        ),
                      ),
                    if (t.status != 'closed') ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: _reply,
                        minLines: 2,
                        maxLines: 5,
                        onChanged: (_) {
                          if (_replyError != null) {
                            setState(() => _replyError = null);
                          }
                        },
                        decoration: InputDecoration(
                            labelText: 'Add a reply for support',
                            errorText: _replyError),
                      ),
                      const SizedBox(height: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(
                            backgroundColor: C.accent,
                            minimumSize: const Size.fromHeight(kHit)),
                        onPressed: _busy ? null : _send,
                        child: Text(_busy ? 'Sending…' : 'Send reply'),
                      ),
                    ],
                  ]);
            },
          ),
        ],
      ),
    );
  }
}
