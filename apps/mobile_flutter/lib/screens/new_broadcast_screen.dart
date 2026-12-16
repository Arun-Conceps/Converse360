import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../core/api.dart';
import '../core/broadcast_compose.dart';
import '../core/theme.dart';
import '../state/auth.dart';
import '../state/broadcast_data.dart';
import '../state/data_c2.dart' show whatsappHealthProvider;
import '../state/data_more.dart';
import '../state/data_ops.dart' show pendingApprovalsProvider;
import '../ui/c2.dart';
import '../ui/polish.dart';
import '../ui/widgets.dart';
import '../core/errors.dart';

/// The five-step campaign wizard (C2.0 handoff C02):
///
///  1. Name, objective and the sending number
///  2. Audience, with the server's eligibility count (opt-outs, missing
///     phones and duplicate numbers removed)
///  3. Approved template, variables and a preview
///  4. Send now or schedule, time zone, estimated Meta cost and spend cap
///  5. Preflight review, approver, submit
///
/// Every number here comes from POST /whatsapp/broadcasts/preflight, which
/// resolves the audience and policy exactly as the real submit does, so
/// the count previewed is the count charged. Submitting never sends when
/// approval is required: the campaign waits in "Awaiting approval".
class NewBroadcastScreen extends ConsumerStatefulWidget {
  const NewBroadcastScreen({super.key});
  @override
  ConsumerState<NewBroadcastScreen> createState() => _NewBroadcastScreenState();
}

const _stepTitles = [
  'Basics',
  'Audience',
  'Message',
  'Schedule & cost',
  'Review',
];

class _NewBroadcastScreenState extends ConsumerState<NewBroadcastScreen> {
  int _step = 0;

  // Step 1
  final _name = TextEditingController();
  Objective? _objective;

  // Step 2
  AudienceKind _kind = AudienceKind.all;
  final Set<String> _ids = {};

  // Step 3
  ComposeTemplate? _template;
  final Map<String, VarFill> _fills = {};
  final Map<String, TextEditingController> _staticCtl = {};

  // Step 4
  DateTime? _when;
  bool _later = false;
  /// C2-14: nothing is pre-selected. "Send now" used to be, so a campaign
  /// went out immediately for anyone who tapped Continue without reading.
  bool _whenChosen = false;
  final _cap = TextEditingController();

  // Step 5
  String? _approverId;
  List<Approver>? _approvers;

  Preflight? _pre;
  bool _checking = false;
  String? _preError;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    // Sender status for step 1.
    WidgetsBinding.instance.addPostFrameCallback((_) => _runPreflight());
  }

  @override
  void dispose() {
    _name.dispose();
    _cap.dispose();
    for (final c in _staticCtl.values) {
      c.dispose();
    }
    super.dispose();
  }

  AudiencePick get _audience => AudiencePick(_kind, ids: _ids.toList());

  List<String> get _keys =>
      _template == null ? const [] : templateVariableKeys(_template!.body);

  String? get _capError {
    try {
      parseMoneyToMinor(_cap.text);
      return null;
    } on FormatException catch (e) {
      return e.message;
    }
  }

  int? get _capMinor =>
      _capError == null ? parseMoneyToMinor(_cap.text) : null;

  bool get _stepValid => switch (_step) {
    0 => _name.text.trim().isNotEmpty && _objective != null,
    1 => _audience.isComplete && (_pre?.eligible ?? 0) > 0,
    2 => _template != null && variablesComplete(_keys, _fills),
    3 =>
      _capError == null &&
          _whenChosen &&
          (!_later ||
              (_when != null &&
                  scheduleError(_when!, DateTime.now()) == null)),
    _ => _pre != null && _pre!.blockers.isEmpty,
  };

  /// Why Continue is disabled, in words (QA-24: it just did nothing).
  String? get _missing {
    if (_stepValid || _checking) return null;
    return switch (_step) {
      0 => _name.text.trim().isEmpty
          ? 'Give the campaign a name to continue.'
          : 'Pick an objective to continue.',
      1 => !_audience.isComplete
          ? 'Choose who receives it to continue.'
          : 'Nobody in this audience can receive the message. Pick another audience.',
      2 => _template == null
          ? 'Pick a template to continue.'
          : 'Fill in every variable in the template to continue.',
      3 => _capError ??
          (!_whenChosen
              ? 'Choose Send now or Schedule to continue.'
              : _when == null
              ? 'Pick a date and time, or choose Send now.'
              : scheduleError(_when!, DateTime.now()) ??
                  'Check the schedule.'),
      _ => _pre == null
          ? 'Checking the campaign…'
          : _pre!.blockers.isEmpty
          ? null
          : _pre!.blockers.first,
    };
  }

  Future<void> _runPreflight() async {
    setState(() {
      _checking = true;
      _preError = null;
    });
    try {
      final res = await ref
          .read(apiProvider)
          .request(
            'POST',
            '/whatsapp/broadcasts/preflight',
            body: {
              if (_audience.isComplete) 'audience': _audience.toJson(),
              if (_template != null) 'template_name': _template!.name,
              if (_template != null) 'template_language': _template!.language,
              'spend_cap_minor': ?_capMinor,
            },
          );
      if (!mounted) return;
      setState(
        () => _pre = Preflight.fromJson(Map<String, dynamic>.from(res as Map)),
      );
    } on ApiException catch (e) {
      if (mounted) setState(() => _preError = e.message);
    } catch (_) {
      if (mounted) setState(() => _preError = 'Could not reach the server.');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _loadApprovers() async {
    if (_approvers != null) return;
    try {
      final res = await ref
          .read(apiProvider)
          .request('GET', '/whatsapp/broadcast-approvals/approvers');
      final list = (res is Map ? res['approvers'] : null) as List? ?? const [];
      if (!mounted) return;
      setState(
        () => _approvers = [
          for (final a in list)
            Approver.fromJson(Map<String, dynamic>.from(a as Map)),
        ],
      );
    } catch (_) {
      if (mounted) setState(() => _approvers = const []);
    }
  }

  Future<void> _next() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_step < 4) {
      setState(() => _step++);
      // Steps 2, 4 and 5 show server numbers; refresh them on arrival.
      if (_step == 1 || _step == 3 || _step == 4) await _runPreflight();
      if (_step == 4 && (_pre?.needsApproval ?? false)) await _loadApprovers();
    } else {
      await _confirmAndSend();
    }
  }

  /// Out of the wizard. QA-28: opened from a link there is nothing under
  /// it to pop back to, and a bare pop() then threw; land on Campaigns.
  void _leave() => context.canPop() ? context.pop() : context.go('/send');

  /// Anything typed or chosen that closing would lose.
  bool get _dirty =>
      _name.text.trim().isNotEmpty ||
      _objective != null ||
      _ids.isNotEmpty ||
      _kind != AudienceKind.all ||
      _template != null ||
      _cap.text.trim().isNotEmpty ||
      _whenChosen;

  /// C2-13: closing a filled-in wizard asks first — it used to throw four
  /// steps of work away on one tap, with no draft to come back to.
  Future<void> _close() async {
    if (!_dirty) {
      _leave();
      return;
    }
    final discard = await showConfirm(
      context,
      icon: Icons.delete_outline_rounded,
      title: 'Discard this campaign?',
      body: 'What you have entered is not saved. Nothing has been sent.',
      cancelLabel: 'Keep editing',
      action: 'Discard',
      danger: true,
    );
    if (discard && mounted) _leave();
  }

  void _back() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_step == 0) {
      _close();
    } else {
      setState(() => _step--);
    }
  }

  Future<void> _pickWhen() async {
    // QA-29: a dialog returns focus to whatever had it when it opened. With
    // the name field focused, closing the time picker re-opened the keyboard
    // and stray taps typed into the field. Nothing holds focus now.
    FocusManager.instance.primaryFocus?.unfocus();
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _when ?? now.add(const Duration(hours: 1)),
      firstDate: now,
      lastDate: now.add(maxScheduleAhead),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(
        _when ?? now.add(const Duration(hours: 1)),
      ),
    );
    if (time == null || !mounted) return;
    setState(
      () => _when = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  String _whenLabel(DateTime d) => DateFormat('EEE d MMM, h:mm a').format(d);

  void _pickTemplate(ComposeTemplate t) {
    setState(() {
      _template = t;
      _fills.clear();
      for (final c in _staticCtl.values) {
        c.dispose();
      }
      _staticCtl.clear();
    });
  }

  Future<void> _confirmAndSend() async {
    final p = _pre!;
    final approval = p.needsApproval;
    final cost = formatMinor(p.estimatedCostMinor, p.currency);
    final ok = await showConfirm(
      context,
      icon: approval
          ? Icons.verified_user_outlined
          : (_later ? Icons.schedule_send_outlined : Icons.send_rounded),
      title: approval
          ? 'Submit for approval?'
          : (_later ? 'Schedule this campaign?' : 'Send this campaign now?'),
      body: approval
          ? 'Nothing is sent until an approver says yes. ${p.eligible} recipients, estimated $cost.'
                '${_later ? ' Once approved, it goes out ${_whenLabel(_when!)} (or straight away, if that time has passed).' : ''}'
          : _later
          ? 'Goes out ${_whenLabel(_when!)} to ${p.eligible} recipients (estimated $cost). You can cancel it until then.'
          : 'Messages go out right away to ${p.eligible} recipients (estimated $cost). You can pause it while it sends, but sent messages cannot be recalled.',
      cancelLabel: 'Back',
      action: approval ? 'Submit' : (_later ? 'Schedule' : 'Send now'),
    );
    if (ok) await _send();
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    try {
      final res = await ref
          .read(apiProvider)
          .request(
            'POST',
            '/whatsapp/broadcasts',
            body: buildBroadcastBody(
              name: _name.text,
              template: _template!,
              audience: _audience,
              fills: _fills,
              scheduledAt: _later ? _when : null,
              objective: _objective,
              spendCapMinor: _capMinor,
              approverId: (_pre?.needsApproval ?? false) ? _approverId : null,
            ),
          );
      final n = res is Map ? res['total_recipients'] : null;
      ref.invalidate(broadcastsProvider);
      // C2-18: Home keeps the approval queue alive, so without this the
      // submitter's own campaign was missing from it for up to 30 s.
      ref.invalidate(pendingApprovalsProvider);
      if (!mounted) return;
      toast(
        context,
        res is Map && res['status'] == 'pending_approval'
            ? 'Sent for approval. Nothing goes out until it is approved.'
            : _later
            ? 'Scheduled for ${_whenLabel(_when!)}.'
            : n is int
            ? 'Campaign queued for $n contact${n == 1 ? '' : 's'}.'
            : 'Campaign queued.',
      );
      _leave();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'Could not reach the server.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step == 0 && !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('New campaign'),
          leading: IconButton(
            tooltip: _step == 0 ? 'Close' : 'Previous step',
            icon: Icon(_step == 0 ? Icons.close : Icons.arrow_back),
            onPressed: _back,
          ),
        ),
        body: MaxWidth(
          child: Column(
            children: [
              _Stepper(step: _step),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: switch (_step) {
                    0 => _basics(),
                    1 => _audienceStep(),
                    2 => _messageStep(),
                    3 => _scheduleStep(),
                    _ => _reviewStep(),
                  },
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                  if (_missing != null)
                    Text(_missing!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: C.muted, fontSize: 12.5)),
                  // Shaded; while checking or sending it keeps its colour
                  // and shows dots instead of turning grey.
                  GradientButton(
                    label: _step < 4
                        ? 'Continue'
                        : (_pre?.needsApproval ?? false)
                        ? 'Submit for approval'
                        : _later
                        ? 'Schedule campaign'
                        : 'Send campaign',
                    icon: _step < 4
                        ? Icons.arrow_forward_rounded
                        : Icons.send_rounded,
                    loading: _sending || _checking,
                    onPressed: _stepValid && !_checking ? _next : null,
                  ),
                  ]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- Step 1 ---------------------------------------------------------------
  List<Widget> _basics() {
    final p = _pre;
    return [
      const SectionLabel('Campaign name'),
      TextField(
        controller: _name,
        onChanged: (_) => setState(() {}),
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          hintText: 'e.g. Diwali offer',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 18),
      const SectionLabel('Objective'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final o in Objective.values)
            ChoiceChip(
              label: Text(o.label),
              tooltip: o.hint,
              selected: _objective == o,
              onSelected: (_) => setState(() => _objective = o),
            ),
        ],
      ),
      if (_objective != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            _objective!.hint,
            style: TextStyle(color: C.muted, fontSize: 12.5),
          ),
        ),
      const SizedBox(height: 18),
      const SectionLabel('Sending number'),
      if (_checking && p == null)
        const _Checking('Checking the sending number…')
      else if (p == null || !p.hasSender)
        Callout(
          _preError ??
              'WhatsApp is not connected for this workspace. Connect it on the web first.',
          icon: Icons.error_outline,
        )
      else
        Container(
          padding: const EdgeInsets.all(12),
          decoration: cardDecoration(),
          child: Column(
            children: [
              // C2-15: the number people recognise, not Meta's internal id
              // (which on a placeholder config read "000000000000000").
              KeyValueRow(
                  'Number',
                  ref.watch(whatsappHealthProvider).value?.phone ??
                      'Not reported by WhatsApp'),
              if (isPlaceholderId(p.senderPhoneId))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Callout(
                      "This number's WhatsApp ID looks like a placeholder. "
                      'Reconnect WhatsApp on the web before sending.',
                      icon: Icons.error_outline),
                ),
              KeyValueRow('Connection', _title(p.senderStatus)),
              KeyValueRow(
                'Quality',
                _title(p.senderQuality) ?? 'Not reported',
              ),
              KeyValueRow('Daily limit tier', p.senderTier ?? 'Not reported'),
            ],
          ),
        ),
    ];
  }

  // ---- Step 2 ---------------------------------------------------------------
  List<Widget> _audienceStep() {
    final p = _pre;
    return [
      const SectionLabel('Who should receive it'),
      SegmentedButton<AudienceKind>(
        segments: const [
          ButtonSegment(value: AudienceKind.all, label: Text('All')),
          ButtonSegment(value: AudienceKind.tags, label: Text('Tags')),
          ButtonSegment(value: AudienceKind.segments, label: Text('Segments')),
        ],
        selected: {_kind},
        showSelectedIcon: false,
        onSelectionChanged: (s) {
          setState(() {
            _kind = s.first;
            _ids.clear();
          });
          _runPreflight();
        },
      ),
      const SizedBox(height: 8),
      if (_kind == AudienceKind.all)
        Text(
          'Every contact with a phone number.',
          style: TextStyle(color: C.muted),
        )
      else
        _options(
          _kind == AudienceKind.tags
              ? ref.watch(audienceTagsProvider)
              : ref.watch(audienceSegmentsProvider),
        ),
      const SizedBox(height: 18),
      const SectionLabel('Eligibility'),
      if (_checking)
        const _Checking('Counting who can receive it…')
      else if (_preError != null)
        Callout(_preError!, icon: Icons.error_outline)
      else if (!_audience.isComplete)
        Text(
          'Pick at least one ${_kind == AudienceKind.tags ? 'tag' : 'segment'}.',
          style: TextStyle(color: C.muted),
        )
      else if (p != null)
        Container(
          padding: const EdgeInsets.all(12),
          decoration: cardDecoration(),
          child: Column(
            children: [
              KeyValueRow('Matched contacts', '${p.matched}'),
              KeyValueRow('No phone number', '- ${p.excludedNoPhone}'),
              KeyValueRow(
                'Opted out (replied STOP)',
                '- ${p.excludedOptedOut}',
              ),
              KeyValueRow('Duplicate numbers', '- ${p.duplicatesRemoved}'),
              const Divider(),
              KeyValueRow(
                'Eligible recipients',
                null,
                trailing: Text(
                  '${p.eligible}',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: C.accent,
                    fontSize: 16,
                  ),
                ),
              ),
              if (p.overMaxRecipients)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Above your workspace limit of ${p.maxRecipients} per campaign. Narrow the audience.',
                    style: TextStyle(color: C.bad, fontSize: 12.5),
                  ),
                ),
            ],
          ),
        ),
    ];
  }

  Widget _options(AsyncValue<List<AudienceOption>> async) {
    return async.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(12),
        child: Center(child: AppLoader()),
      ),
      error: (e, _) => Text('Could not load. ${friendlyError(e)}'),
      data: (list) => list.isEmpty
          ? Text(
              'None yet. Create ${_kind == AudienceKind.tags ? 'tags' : 'segments'} on the web or from a contact.',
              style: TextStyle(color: C.muted),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final o in list)
                      FilterChip(
                        label: Text(
                          o.note == null ? o.name : '${o.name} · ${o.note}',
                        ),
                        avatar: o.warning == null
                            ? null
                            : Icon(Icons.error_outline, size: 18, color: C.bad),
                        selected: _ids.contains(o.id),
                        onSelected: (v) {
                          setState(
                            () => v ? _ids.add(o.id) : _ids.remove(o.id),
                          );
                          _runPreflight();
                        },
                      ),
                  ],
                ),
                // C2-02: say WHY a live filter matches nobody, instead of
                // leaving "Matched contacts 0" to look like an empty audience.
                for (final o in list)
                  if (o.warning != null && _ids.contains(o.id))
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Callout(
                        '${o.name}: ${o.warning}',
                        icon: Icons.error_outline,
                      ),
                    ),
              ],
            ),
    );
  }

  // ---- Step 3 ---------------------------------------------------------------
  List<Widget> _messageStep() {
    return [
      const SectionLabel('Approved template'),
      _templates(),
      if (_keys.isNotEmpty) ...[
        const SizedBox(height: 18),
        const SectionLabel('Fill in the variables'),
        for (final k in _keys) _variableRow(k),
      ],
      if (_template != null) ...[
        const SizedBox(height: 18),
        const SectionLabel('Preview'),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: C.out,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(previewBody(_template!.body, _fills)),
        ),
        const SizedBox(height: 6),
        Text(
          'Language: ${_template!.language}',
          style: TextStyle(color: C.muted, fontSize: 12.5),
        ),
      ],
    ];
  }

  Widget _templates() {
    final t = ref.watch(composeTemplatesProvider);
    return t.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: AppLoader(label: 'Loading templates…')),
      ),
      error: (e, _) => Text('Could not load templates. ${friendlyError(e)}'),
      data: (list) {
        if (list.isEmpty) {
          return Text(
            'No approved templates yet. Create and submit one on the web first.',
            style: TextStyle(color: C.muted),
          );
        }
        return Column(
          spacing: 8,
          children: [
            for (final x in list)
              _TemplateTile(
                template: x,
                selected:
                    _template?.name == x.name &&
                    _template?.language == x.language,
                onTap: x.unsupportedReason == null
                    ? () => _pickTemplate(x)
                    : null,
              ),
          ],
        );
      },
    );
  }

  Widget _variableRow(String key) {
    final fill = _fills[key];
    final isField = fill is FieldFill;
    final ctl = _staticCtl.putIfAbsent(key, () => TextEditingController());
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('{{$key}}', style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Same for all')),
              ButtonSegment(value: true, label: Text("Contact's field")),
            ],
            selected: {isField},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() {
              _fills[key] = s.first
                  ? const FieldFill('name')
                  : StaticFill(ctl.text);
            }),
          ),
          const SizedBox(height: 8),
          if (isField)
            DropdownButtonFormField<String>(
              initialValue: fill.field,
              decoration: const InputDecoration(border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'name', child: Text('Name')),
                DropdownMenuItem(value: 'company', child: Text('Company')),
                DropdownMenuItem(value: 'email', child: Text('Email')),
                DropdownMenuItem(value: 'phone', child: Text('Phone')),
              ],
              onChanged: (v) =>
                  setState(() => _fills[key] = FieldFill(v ?? 'name')),
            )
          else
            TextField(
              controller: ctl,
              onChanged: (v) => setState(() => _fills[key] = StaticFill(v)),
              decoration: const InputDecoration(
                hintText: 'Text to send',
                border: OutlineInputBorder(),
              ),
            ),
        ],
      ),
    );
  }

  // ---- Step 4 ---------------------------------------------------------------
  List<Widget> _scheduleStep() {
    final p = _pre;
    final now = DateTime.now();
    final offset = now.timeZoneOffset;
    final sign = offset.isNegative ? '-' : '+';
    final hh = offset.inHours.abs().toString().padLeft(2, '0');
    final mm = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
    final currency = p?.currency ?? 'INR';
    return [
      const SectionLabel('When'),
      SegmentedButton<bool>(
        segments: const [
          ButtonSegment(value: false, label: Text('Send now')),
          ButtonSegment(value: true, label: Text('Schedule')),
        ],
        selected: _whenChosen ? {_later} : const <bool>{},
        emptySelectionAllowed: true,
        showSelectedIcon: false,
        onSelectionChanged: (s) => setState(() {
          if (s.isEmpty) return; // tapping the chosen one keeps it chosen
          _whenChosen = true;
          _later = s.first;
          if (!_later) _when = null;
        }),
      ),
      if (_later) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _pickWhen,
          icon: const Icon(Icons.schedule),
          label: Text(
            _when == null ? 'Pick date and time' : _whenLabel(_when!),
          ),
        ),
        if (_when != null && scheduleError(_when!, DateTime.now()) != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              scheduleError(_when!, DateTime.now())!,
              style: TextStyle(color: C.bad, fontSize: 12.5),
            ),
          ),
      ],
      const SizedBox(height: 6),
      Text(
        "Time zone: ${now.timeZoneName} (UTC$sign$hh:$mm), this phone's setting.",
        style: TextStyle(color: C.muted, fontSize: 12.5),
      ),
      const SizedBox(height: 18),
      const SectionLabel('Estimated Meta cost'),
      if (_checking)
        const _Checking('Estimating the cost…')
      else if (p != null)
        Container(
          padding: const EdgeInsets.all(12),
          decoration: cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KeyValueRow('Recipients', '${p.eligible}'),
              KeyValueRow(
                'Rate per message',
                formatMinor(p.rateMinor, p.currency),
              ),
              const Divider(),
              KeyValueRow(
                'Estimated total',
                null,
                trailing: Text(
                  formatMinor(p.estimatedCostMinor, p.currency),
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: C.accent,
                    fontSize: 16,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                "An estimate. Meta bills your WhatsApp account directly, and the real rate depends on each recipient's country.",
                style: TextStyle(color: C.muted, fontSize: 12),
              ),
            ],
          ),
        ),
      const SizedBox(height: 18),
      const SectionLabel('Spend cap (optional)'),
      TextField(
        controller: _cap,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (_) => setState(() {}),
        onEditingComplete: () {
          FocusScope.of(context).unfocus();
          _runPreflight();
        },
        decoration: InputDecoration(
          prefixText: currency == 'INR' ? '₹ ' : '$currency ',
          hintText: 'No cap',
          errorText: _capError,
          helperText: 'The campaign is refused if the estimate is above this.',
          border: const OutlineInputBorder(),
        ),
      ),
      if (p?.spendRefusal != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            p!.spendRefusal!,
            style: TextStyle(color: C.bad, fontSize: 12.5),
          ),
        ),
    ];
  }

  // ---- Step 5 ---------------------------------------------------------------
  List<Widget> _reviewStep() {
    final p = _pre;
    if (_checking || p == null) {
      return [
        if (_preError != null)
          Callout(_preError!, icon: Icons.error_outline)
        else
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: AppLoader(label: 'Checking the campaign…')),
          ),
      ];
    }
    final blockers = p.blockers;
    final cap = _capMinor;
    return [
      const SectionLabel('Preflight'),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: cardDecoration(),
        child: Column(
          children: [
            _Check('WhatsApp number connected', p.hasSender),
            _Check('Template approved by Meta', p.templateProblem == null),
            _Check(
              '${p.eligible} eligible recipients',
              p.eligible > 0 && !p.overMaxRecipients,
            ),
            const _Check('Opt-outs and duplicates removed', true),
            _Check('Within spend limits', p.spendRefusal == null),
          ],
        ),
      ),
      if (blockers.isNotEmpty) ...[
        const SizedBox(height: 12),
        for (final b in blockers)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Callout(b, icon: Icons.block),
          ),
      ],
      const SizedBox(height: 18),
      const SectionLabel('Summary'),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: cardDecoration(),
        child: Column(
          children: [
            KeyValueRow('Name', _name.text.trim()),
            KeyValueRow('Objective', _objective?.label),
            KeyValueRow('Template', _template?.name),
            KeyValueRow('Recipients', '${p.eligible}'),
            KeyValueRow(
              'When',
              _later && _when != null ? _whenLabel(_when!) : 'Right away',
            ),
            KeyValueRow(
              'Estimated cost',
              formatMinor(p.estimatedCostMinor, p.currency),
            ),
            KeyValueRow(
              'Spend cap',
              cap == null ? 'None' : formatMinor(cap, p.currency),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      const SectionLabel('Approval'),
      if (!p.needsApproval)
        const Callout(
          'No approval needed under your workspace policy. It goes out when you submit.',
          icon: Icons.check_circle_outline,
        )
      else ...[
        const Callout(
          'This campaign needs approval. It waits in "Awaiting approval" and nothing is sent until an approver says yes.',
          icon: Icons.verified_user_outlined,
        ),
        const SizedBox(height: 10),
        if (_approvers == null)
          const _Checking('Loading approvers…')
        else
          DropdownButtonFormField<String?>(
            initialValue: _approverId,
            decoration: const InputDecoration(
              labelText: 'Ask a specific approver (optional)',
              border: OutlineInputBorder(),
            ),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('Any approver'),
              ),
              for (final a in _approvers!)
                DropdownMenuItem<String?>(
                  value: a.userId,
                  child: Text('${a.name} · ${_title(a.role) ?? ''}'),
                ),
            ],
            onChanged: (v) => setState(() => _approverId = v),
          ),
        const SizedBox(height: 6),
        Text(
          'The person you pick gets a notification. Any approver can still decide.',
          style: TextStyle(color: C.muted, fontSize: 12.5),
        ),
      ],
    ];
  }
}

String? _title(String? s) {
  if (s == null || s.isEmpty) return null;
  final t = s.toLowerCase().replaceAll('_', ' ');
  return t[0].toUpperCase() + t.substring(1);
}

/// A step that is waiting on the server: soft card, moving dots and what is
/// being checked (it used to be a bare progress bar under the label).
class _Checking extends StatelessWidget {
  const _Checking(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: cardDecoration(radius: 14),
        child: Row(spacing: 12, children: [
          const AppLoader(size: 7),
          Expanded(
            child: Text(label,
                style: TextStyle(color: C.muted, fontSize: 13)),
          ),
        ]),
      );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.step});
  final int step;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < _stepTitles.length; i++) ...[
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: i <= step ? C.accent : C.line,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                if (i < _stepTitles.length - 1) const SizedBox(width: 4),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              'Step ${step + 1} of ${_stepTitles.length} · ${_stepTitles[step]}',
              style: TextStyle(
                color: C.muted,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Check extends StatelessWidget {
  const _Check(this.label, this.ok);
  final String label;
  final bool ok;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Icon(
          ok ? Icons.check_circle : Icons.cancel,
          color: ok ? C.accent : C.bad,
          size: 20,
          semanticLabel: ok ? 'Passed' : 'Failed',
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(label)),
      ],
    ),
  );
}

class _TemplateTile extends StatelessWidget {
  const _TemplateTile({
    required this.template,
    required this.selected,
    required this.onTap,
  });
  final ComposeTemplate template;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final reason = template.unsupportedReason;
    return Opacity(
      opacity: onTap == null ? 0.55 : 1,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selected ? C.accentSoft : C.surface,
            border: Border.all(color: selected ? C.accent : C.line),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                template.name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                template.body,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: C.muted, fontSize: 13),
              ),
              if (reason != null) ...[
                const SizedBox(height: 6),
                Text(
                  reason,
                  style: TextStyle(color: C.warn, fontSize: 12.5),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
