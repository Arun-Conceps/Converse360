import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'campaign_report.dart';
import 'models.dart' show glyphSafe;
import 'models_more.dart';
import '../state/campaign_report_data.dart';
import '../ui/c2.dart' show fmtInt;
import 'inbox_logic.dart' show shortDay;

/// Campaign reports as PDF: one campaign, or the whole list with totals.
///
/// Every figure comes from campaign_report.dart (pctOf, CampaignTotals,
/// wentOut, notSentOf), the same rules the report sheet and the Reports
/// screen use, so the PDF can never disagree with the screen. Recipients,
/// details and the approval trail come from [CampaignReportData].

const _green = PdfColor.fromInt(0xFF0B7A5C);
const _muted = PdfColor.fromInt(0xFF5D6F66);
const _ink = PdfColor.fromInt(0xFF12201A);
const _line = PdfColor.fromInt(0xFFDBE3DF);
const _headBg = PdfColor.fromInt(0xFFEEF3F1);
const _zebra = PdfColor.fromInt(0xFFF7FAF9);
const _tileBg = PdfColor.fromInt(0xFFF4F8F6);

Future<pw.ThemeData> _theme() async {
  final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/PlusJakartaSans-Regular.ttf'));
  final medium = pw.Font.ttf(
      await rootBundle.load('assets/fonts/PlusJakartaSans-Medium.ttf'));
  return pw.ThemeData.withFont(base: regular, bold: medium);
}

String _safe(String s) => glyphSafe(s);

String _dayTime(DateTime? t, {bool year = false}) {
  if (t == null) return '-';
  final l = t.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  final m = l.minute.toString().padLeft(2, '0');
  return '${shortDay(l)}${year ? ' ${l.year}' : ''}, $h:$m ${l.hour < 12 ? 'AM' : 'PM'}';
}

/// Compact, one line in a table cell: "15 Dec 17:21".
String _cellTime(DateTime? t) {
  if (t == null) return '-';
  final l = t.toLocal();
  return '${shortDay(l)} ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

String _humanise(String s) {
  final t = s.replaceAll('_', ' ').trim();
  return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
}

// ---- status pills --------------------------------------------------------------

typedef _Tone = (PdfColor bg, PdfColor fg);

const _toneGreen = (PdfColor.fromInt(0xFFDDF2E9), PdfColor.fromInt(0xFF0B6B50));
const _toneBlue = (PdfColor.fromInt(0xFFE1ECFA), PdfColor.fromInt(0xFF1F5AA6));
const _toneAmber = (PdfColor.fromInt(0xFFFBEFD6), PdfColor.fromInt(0xFF8A5A00));
const _toneRed = (PdfColor.fromInt(0xFFFBE3E1), PdfColor.fromInt(0xFFA8322A));
const _toneGrey = (PdfColor.fromInt(0xFFEAEFED), PdfColor.fromInt(0xFF4E5E57));
const _tonePurple = (PdfColor.fromInt(0xFFEDE6FA), PdfColor.fromInt(0xFF5B3BA0));

String _status(String s) => switch (s) {
      'pending_approval' => 'Waiting for approval',
      'sent' => 'Sent',
      'sending' => 'Sending',
      'queued' => 'Starting',
      'scheduled' => 'Scheduled',
      'paused' => 'Paused',
      'cancelled' => 'Cancelled',
      'rejected' => 'Rejected',
      'failed' => 'Failed',
      'draft' => 'Draft',
      _ => _humanise(s),
    };

_Tone _campaignTone(String s) => switch (s) {
      'sent' => _toneGreen,
      'sending' || 'queued' => _toneBlue,
      'scheduled' || 'pending_approval' || 'paused' => _toneAmber,
      'rejected' || 'failed' => _toneRed,
      _ => _toneGrey,
    };

(String, _Tone) _recipientStatus(String s, bool campaignWentOut) =>
    switch (s) {
      'replied' => ('Replied', _tonePurple),
      'read' => ('Read', _toneGreen),
      'delivered' => ('Delivered', _toneBlue),
      'sent' => ('Sent', _toneBlue),
      'failed' => ('Failed', _toneRed),
      'skipped' => ('Skipped', _toneGrey),
      'pending' when !campaignWentOut => ('Not sent', _toneGrey),
      'pending' => ('Pending', _toneAmber),
      _ => (_humanise(s), _toneGrey),
    };

pw.Widget _pill(String text, _Tone tone, {double size = 8}) => pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: pw.BoxDecoration(
        color: tone.$1,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8)),
      ),
      child: pw.Text(text,
          style: pw.TextStyle(
              fontSize: size, color: tone.$2, fontWeight: pw.FontWeight.bold)),
    );

// ---- layout pieces -------------------------------------------------------------

pw.Widget _header({
  required String kind,
  required String title,
  required String subtitle,
  String? workspace,
  pw.Widget? pill,
}) =>
    pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Row(children: [
          pw.Text('Converse360',
              style: pw.TextStyle(
                  fontSize: 10, color: _green, fontWeight: pw.FontWeight.bold)),
          pw.Text('  ·  $kind',
              style: const pw.TextStyle(fontSize: 10, color: _muted)),
          pw.Spacer(),
          if (workspace != null && workspace.trim().isNotEmpty)
            pw.Text(_safe(workspace),
                style: const pw.TextStyle(fontSize: 10, color: _muted)),
        ]),
        pw.SizedBox(height: 6),
        pw.Container(height: 1.4, color: _green),
        pw.SizedBox(height: 14),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
          pw.Flexible(
            child: pw.Text(_safe(title),
                style: pw.TextStyle(
                    fontSize: 21, fontWeight: pw.FontWeight.bold, color: _ink)),
          ),
          if (pill != null) ...[pw.SizedBox(width: 10), pill],
        ]),
        if (subtitle.isNotEmpty) ...[
          pw.SizedBox(height: 4),
          pw.Text(_safe(subtitle),
              style: const pw.TextStyle(fontSize: 10.5, color: _muted)),
        ],
        pw.SizedBox(height: 6),
      ],
    );

pw.Widget _section(String title, {String? trailing}) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 16, bottom: 6),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(children: [
            pw.Text(title.toUpperCase(),
                style: pw.TextStyle(
                    fontSize: 12,
                    color: _muted,
                    letterSpacing: 0.8,
                    fontWeight: pw.FontWeight.bold)),
            pw.Spacer(),
            if (trailing != null)
              pw.Text(trailing,
                  style: const pw.TextStyle(fontSize: 9, color: _muted)),
          ]),
          pw.SizedBox(height: 4),
          pw.Container(height: 0.6, color: _line),
        ],
      ),
    );

pw.Widget _tiles(List<(String, int, String?)> tiles) => pw.Row(
      children: [
        for (var i = 0; i < tiles.length; i++) ...[
          if (i > 0) pw.SizedBox(width: 6),
          pw.Expanded(
            child: pw.Container(
              padding:
                  const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              decoration: const pw.BoxDecoration(
                color: _tileBg,
                borderRadius: pw.BorderRadius.all(pw.Radius.circular(8)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(tiles[i].$1,
                      style: const pw.TextStyle(fontSize: 8.5, color: _muted)),
                  pw.SizedBox(height: 3),
                  pw.Text(fmtInt(tiles[i].$2),
                      style: pw.TextStyle(
                          fontSize: 15,
                          color: _ink,
                          fontWeight: pw.FontWeight.bold)),
                  pw.SizedBox(height: 1),
                  pw.Text(tiles[i].$3 ?? ' ',
                      style: const pw.TextStyle(fontSize: 8.5, color: _green)),
                ],
              ),
            ),
          ),
        ],
      ],
    );

pw.Widget _notice(String text) => pw.Container(
      margin: const pw.EdgeInsets.only(top: 10),
      padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: const pw.BoxDecoration(
        color: _tileBg,
        border: pw.Border(left: pw.BorderSide(color: _green, width: 2)),
      ),
      child: pw.Text(text, style: const pw.TextStyle(fontSize: 10, color: _ink)),
    );

/// Two-column key/value list; a value may be a widget (the status pill).
pw.Widget _details(List<(String, Object)> rows) => pw.Table(
      columnWidths: const {
        0: pw.FixedColumnWidth(130),
        1: pw.FlexColumnWidth(),
      },
      children: [
        for (var i = 0; i < rows.length; i++)
          pw.TableRow(
            decoration: pw.BoxDecoration(
              color: i.isOdd ? _zebra : null,
              border: const pw.Border(
                  bottom: pw.BorderSide(color: _line, width: 0.5)),
            ),
            children: [
              pw.Padding(
                padding:
                    const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: pw.Text(rows[i].$1,
                    style: const pw.TextStyle(fontSize: 10, color: _muted)),
              ),
              pw.Padding(
                padding:
                    const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: switch (rows[i].$2) {
                  final pw.Widget w =>
                    pw.Align(alignment: pw.Alignment.centerLeft, child: w),
                  final v => pw.Text(_safe('$v'),
                      style: const pw.TextStyle(fontSize: 10, color: _ink)),
                },
              ),
            ],
          ),
      ],
    );

/// A table with a shaded header row and zebra rows. A cell is a String or
/// a widget; [numeric] columns are right-aligned.
pw.Widget _table({
  required List<String> headers,
  required List<List<Object>> rows,
  required Map<int, pw.TableColumnWidth> widths,
  Set<int> numeric = const {},
  double fontSize = 9,
}) {
  pw.Widget cell(Object v, int col, {bool head = false}) {
    final align = numeric.contains(col)
        ? pw.Alignment.centerRight
        : pw.Alignment.centerLeft;
    return pw.Container(
      alignment: align,
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
      child: v is pw.Widget
          ? v
          : pw.Text(_safe('$v'),
              textAlign:
                  numeric.contains(col) ? pw.TextAlign.right : pw.TextAlign.left,
              style: pw.TextStyle(
                  fontSize: head ? fontSize - 0.5 : fontSize,
                  color: head ? _muted : _ink,
                  fontWeight:
                      head ? pw.FontWeight.bold : pw.FontWeight.normal)),
    );
  }

  return pw.Table(
    columnWidths: widths,
    defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
    children: [
      pw.TableRow(
        repeat: true,
        decoration: const pw.BoxDecoration(color: _headBg),
        children: [
          for (var c = 0; c < headers.length; c++)
            cell(headers[c], c, head: true),
        ],
      ),
      for (var r = 0; r < rows.length; r++)
        pw.TableRow(
          decoration: pw.BoxDecoration(
            color: r.isOdd ? _zebra : null,
            border:
                const pw.Border(bottom: pw.BorderSide(color: _line, width: 0.4)),
          ),
          children: [
            for (var c = 0; c < rows[r].length; c++) cell(rows[r][c], c),
          ],
        ),
    ],
  );
}

pw.Widget _footer(pw.Context ctx, DateTime now, String? workspace) =>
    pw.Container(
      padding: const pw.EdgeInsets.only(top: 6),
      decoration: const pw.BoxDecoration(
          border: pw.Border(top: pw.BorderSide(color: _line, width: 0.5))),
      child: pw.Row(children: [
        pw.Text(
            [
              'Generated ${_dayTime(now, year: true)}',
              if (workspace != null && workspace.trim().isNotEmpty)
                _safe(workspace),
              'Numbers are those WhatsApp reported',
            ].join('  ·  '),
            style: const pw.TextStyle(fontSize: 8, color: _muted)),
        pw.Spacer(),
        pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: _muted)),
      ]),
    );

pw.MultiPage _page(
  pw.ThemeData theme,
  DateTime now,
  String? workspace,
  List<pw.Widget> Function(pw.Context) build,
) =>
    pw.MultiPage(
      theme: theme,
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(32, 30, 32, 26),
      // 1,000 recipients run to ~35 pages; the default cap is 20.
      maxPages: 200,
      footer: (ctx) => _footer(ctx, now, workspace),
      build: build,
    );

String _money(int minor, String? currency) {
  final major = (minor / 100).toStringAsFixed(2);
  return '${(currency ?? 'INR').toUpperCase()} $major';
}

String _decision(String d) => switch (d) {
      'submitted' => 'Submitted for approval',
      'approved' => 'Approved',
      'rejected' => 'Rejected',
      'paused' => 'Paused',
      'resumed' => 'Resumed',
      'cancelled' => 'Cancelled',
      _ => _humanise(d),
    };

// ---- one campaign --------------------------------------------------------------

Future<Uint8List> buildCampaignPdf(Broadcast b,
    {CampaignReportData? data}) async {
  final theme = await _theme();
  final now = DateTime.now();
  final d = data ?? const CampaignReportData();
  final out = wentOut(b);
  String? share(int n) => pctOf(n, b.total);

  final template = [
    b.templateName,
    if (d.templateLanguage != null) d.templateLanguage!,
    if (d.templateCategory != null) _humanise(d.templateCategory!.toLowerCase()),
  ].join(' · ');

  ReportApproval? last(String decision) {
    ReportApproval? hit;
    for (final a in d.approvals) {
      if (a.decision == decision) hit = a;
    }
    return hit;
  }

  String who(ReportApproval a) =>
      '${a.actor ?? 'A teammate'} · ${_dayTime(a.at, year: true)}';

  final submitted = last('submitted');
  final approved = last('approved');
  final rejected = last('rejected');
  final finished = b.status == 'sent' ||
      b.status == 'failed' ||
      (b.status == 'cancelled' && out);

  final details = <(String, Object)>[
    ('Campaign', b.name),
    ('Status', _pill(_status(b.status), _campaignTone(b.status), size: 8.5)),
    if (d.objective != null && d.objective!.trim().isNotEmpty)
      ('Objective', _humanise(d.objective!)),
    ('Template', template),
    if (d.sendingNumber != null) ('Sending number', d.sendingNumber!),
    ('Audience', d.audience ?? '${fmtInt(b.total)} contacts'),
    ('Recipients', fmtInt(b.total)),
    if (d.createdBy != null) ('Created by', d.createdBy!),
    ('Created', _dayTime(b.createdAt, year: true)),
    if (b.scheduledAt != null)
      ('Scheduled for', _dayTime(b.scheduledAt, year: true)),
    if (finished && d.lastUpdate != null)
      ('Finished', _dayTime(d.lastUpdate, year: true)),
    if (submitted != null) ('Submitted by', who(submitted)),
    if (approved != null) ('Approved by', who(approved)),
    if (rejected != null) ('Rejected by', who(rejected)),
    if (rejected?.reason != null && rejected!.reason!.trim().isNotEmpty)
      ('Rejection reason', rejected.reason!),
    if (d.estimatedCostMinor != null)
      ('Estimated cost', '${_money(d.estimatedCostMinor!, d.costCurrency)} (estimate; Meta bills you directly)'),
  ];

  final anyError = d.recipients.any((r) => (r.error ?? '').trim().isNotEmpty);
  final recipientRows = <List<Object>>[
    for (var i = 0; i < d.recipients.length; i++)
      () {
        final r = d.recipients[i];
        final (label, tone) = _recipientStatus(r.status, out);
        return <Object>[
          '${i + 1}',
          r.label,
          r.phone ?? '-',
          _pill(label, tone),
          _cellTime(r.sentAt),
          _cellTime(r.deliveredAt),
          _cellTime(r.readAt),
          if (anyError) (r.error ?? '').trim().isEmpty ? '' : r.error!.trim(),
        ];
      }(),
  ];

  final doc = pw.Document(title: b.name, author: 'Converse360');
  doc.addPage(_page(theme, now, d.workspace, (ctx) => [
        _header(
          kind: 'Campaign report',
          title: b.name,
          subtitle: 'Template ${b.templateName}  ·  created ${_dayTime(b.createdAt, year: true)}',
          workspace: d.workspace,
          pill: _pill(_status(b.status), _campaignTone(b.status), size: 9),
        ),
        if (out) ...[
          pw.SizedBox(height: 8),
          _tiles([
            ('Recipients', b.total, 'audience'),
            ('Sent', b.sent, share(b.sent)),
            ('Delivered', b.delivered, share(b.delivered)),
            ('Read', b.read, share(b.read)),
            ('Replied', b.replied, share(b.replied)),
            ('Failed', b.failed, share(b.failed)),
          ]),
          pw.SizedBox(height: 4),
          pw.Text(
              [
                'Percentages are of the ${fmtInt(b.total)} recipients.',
                if (notSentOf(b) > 0)
                  '${fmtInt(notSentOf(b))} not sent (skipped or never accepted).',
                'Read counts only people who have read receipts on.',
              ].join(' '),
              style: const pw.TextStyle(fontSize: 8.5, color: _muted)),
        ] else
          _notice(switch (b.status) {
            'rejected' => 'This campaign was rejected and never sent. The recipients below were its audience.',
            'cancelled' => 'This campaign was cancelled before it went out. Nothing was sent.',
            'pending_approval' => 'Waiting for approval. Nothing has been sent yet.',
            'scheduled' => 'Scheduled. Nothing has been sent yet.',
            _ => 'This campaign has not gone out yet, so there are no delivery figures.',
          }),
        _section('Campaign details'),
        _details(details),
        // The details already name who submitted, approved and rejected;
        // the full trail adds value only when there is more to it.
        if (d.approvals.length > 2 ||
            d.approvals.any((a) => !const {'submitted', 'approved', 'rejected'}
                .contains(a.decision))) ...[
          _section('Approval trail'),
          _table(
            headers: const ['Action', 'By', 'When', 'Reason'],
            widths: const {
              0: pw.FlexColumnWidth(1.6),
              1: pw.FlexColumnWidth(1.6),
              2: pw.FlexColumnWidth(1.5),
              3: pw.FlexColumnWidth(2.6),
            },
            rows: [
              for (final a in d.approvals)
                [
                  _decision(a.decision),
                  a.actor ?? 'A teammate',
                  _dayTime(a.at, year: true),
                  (a.reason ?? '').trim().isEmpty ? '-' : a.reason!.trim(),
                ],
            ],
          ),
        ],
        _section('Recipients',
            trailing: d.recipients.isEmpty
                ? null
                : d.truncated
                    ? 'First ${fmtInt(d.recipients.length)} of ${fmtInt(d.recipientCount)}'
                    : '${fmtInt(d.recipientCount)} ${d.recipientCount == 1 ? 'person' : 'people'}'),
        if (d.recipients.isEmpty)
          pw.Text(
              data == null
                  ? 'The recipient list could not be loaded.'
                  : 'No recipient records for this campaign.',
              style: const pw.TextStyle(fontSize: 10, color: _muted))
        else
          _table(
            headers: [
              '#',
              'Contact',
              'Phone',
              'Status',
              'Sent',
              'Delivered',
              'Read',
              if (anyError) 'Reason',
            ],
            fontSize: 8.5,
            widths: {
              0: const pw.FixedColumnWidth(22),
              1: const pw.FlexColumnWidth(2),
              2: const pw.FlexColumnWidth(1.5),
              3: const pw.FixedColumnWidth(60),
              4: const pw.FlexColumnWidth(1.25),
              5: const pw.FlexColumnWidth(1.25),
              6: const pw.FlexColumnWidth(1.25),
              if (anyError) 7: const pw.FlexColumnWidth(2),
            },
            numeric: const {0},
            rows: recipientRows,
          ),
        if (d.truncated)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 6),
            child: pw.Text(
                'Showing the first ${fmtInt(d.recipients.length)} of ${fmtInt(d.recipientCount)} recipients.',
                style: const pw.TextStyle(fontSize: 8.5, color: _muted)),
          ),
      ]));
  return doc.save();
}

// ---- every campaign ------------------------------------------------------------

Future<Uint8List> buildCampaignsPdf(List<Broadcast> all,
    {String? workspace}) async {
  final theme = await _theme();
  final now = DateTime.now();
  final t = CampaignTotals(all);
  String share(int n) => pctOf(n, t.recipients);

  final doc = pw.Document(title: 'Campaign reports', author: 'Converse360');
  doc.addPage(_page(theme, now, workspace, (ctx) => [
        _header(
          kind: 'Campaign reports',
          title: 'All campaigns',
          subtitle:
              '${fmtInt(t.allCount)} ${t.allCount == 1 ? 'campaign' : 'campaigns'}  ·  ${fmtInt(t.campaigns)} went out',
          workspace: workspace,
        ),
        if (t.campaigns > 0) ...[
          pw.SizedBox(height: 8),
          _tiles([
            ('Recipients', t.recipients, 'audience'),
            ('Sent', t.sent, share(t.sent)),
            ('Delivered', t.delivered, share(t.delivered)),
            ('Read', t.read, share(t.read)),
            ('Replied', t.replied, share(t.replied)),
            ('Failed', t.failed, share(t.failed)),
          ]),
          pw.SizedBox(height: 4),
          pw.Text(
              'Totals count only the ${t.campaigns == 1 ? 'campaign' : '${fmtInt(t.campaigns)} campaigns'} that went out; percentages are of their ${fmtInt(t.recipients)} recipients.',
              style: const pw.TextStyle(fontSize: 8.5, color: _muted)),
        ] else
          _notice('None of these campaigns has gone out yet, so there are no delivery figures.'),
        _section('Campaigns'),
        if (all.isEmpty)
          pw.Text('No campaigns yet.',
              style: const pw.TextStyle(fontSize: 10, color: _muted))
        else
          _table(
            headers: const [
              'Campaign',
              'Status',
              'Created',
              'Recipients',
              'Sent',
              'Delivered',
              'Read',
              'Replied',
              'Failed',
            ],
            fontSize: 8.5,
            widths: const {
              0: pw.FlexColumnWidth(2.6),
              1: pw.FixedColumnWidth(78),
              2: pw.FlexColumnWidth(1.1),
              3: pw.FlexColumnWidth(1.1),
              4: pw.FlexColumnWidth(0.9),
              5: pw.FlexColumnWidth(1.1),
              6: pw.FlexColumnWidth(0.9),
              7: pw.FlexColumnWidth(1),
              8: pw.FlexColumnWidth(0.9),
            },
            numeric: const {3, 4, 5, 6, 7, 8},
            rows: [
              for (final b in all)
                () {
                  final o = wentOut(b);
                  String n(int v) => o ? fmtInt(v) : '-';
                  return <Object>[
                    b.name,
                    _pill(_status(b.status), _campaignTone(b.status)),
                    shortDay(b.createdAt),
                    fmtInt(b.total),
                    n(b.sent),
                    n(b.delivered),
                    n(b.read),
                    n(b.replied),
                    n(b.failed),
                  ];
                }(),
            ],
          ),
      ]));
  return doc.save();
}

String _fileSafe(String s) {
  final t = s.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-').toLowerCase();
  final c = t.replaceAll(RegExp(r'^-+|-+$'), '');
  return c.isEmpty ? 'campaign' : c;
}

Future<void> shareCampaignPdf(Broadcast b, {CampaignReportData? data}) async {
  await Printing.sharePdf(
    bytes: await buildCampaignPdf(b, data: data),
    filename: 'campaign-${_fileSafe(b.name)}.pdf',
  );
}

Future<void> shareCampaignsPdf(List<Broadcast> all, {String? workspace}) async {
  final d = DateTime.now();
  final day =
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  await Printing.sharePdf(
    bytes: await buildCampaignsPdf(all, workspace: workspace),
    filename: 'campaign-reports-$day.pdf',
  );
}
