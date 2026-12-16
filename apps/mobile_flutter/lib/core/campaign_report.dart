import 'inbox_logic.dart' show shortDay;
import 'models_more.dart';

// One set of rules for every campaign number on the phone.
//
// QA-08: the same campaign used to show Delivered as "% of sent" in the
// Campaigns tab, "% of recipients" in Campaign reports, and the totals used
// "% of accepted" for one figure and "% of delivered" for the next — while
// summing recipients of campaigns that never went out (rejected, cancelled,
// still scheduled). Every screen now reads these helpers.

/// Statuses in which nothing has been handed to WhatsApp yet, and never
/// will be for the last three.
const notSentStatuses = {
  'draft',
  'pending_approval',
  'scheduled',
  'queued',
  'rejected',
  'cancelled',
};

/// Has any of it gone out? A cancelled-while-paused campaign HAS (some
/// messages left before the cancel), so the counters decide, not only the
/// status.
bool wentOut(Broadcast b) =>
    !notSentStatuses.contains(b.status) || b.sent > 0 || b.failed > 0;

/// Percentage of [part] in [whole], whole numbers: "45%"; "0%" when the
/// whole is empty (product decision: figures never read "N/A").
String pctOf(int part, int whole) =>
    whole <= 0 ? '0%' : '${(part * 100 / whole).round()}%';

/// The funnel, always as a share of the SAME base: the recipients the
/// campaign was addressed to. Sent ⊇ delivered ⊇ read ⊇ replied (the
/// counters are cumulative, migration 005), so the shares only ever fall.
class CampaignTotals {
  CampaignTotals(Iterable<Broadcast> all)
    : this._(all.where(wentOut).toList(), all.length);

  CampaignTotals._(List<Broadcast> out, this.allCount)
    : campaigns = out.length,
      recipients = out.fold(0, (a, b) => a + b.total),
      sent = out.fold(0, (a, b) => a + b.sent),
      delivered = out.fold(0, (a, b) => a + b.delivered),
      read = out.fold(0, (a, b) => a + b.read),
      replied = out.fold(0, (a, b) => a + b.replied),
      failed = out.fold(0, (a, b) => a + b.failed);

  /// Every campaign in the list, sent or not.
  final int allCount;

  /// Only campaigns that went out; every figure below is over these.
  final int campaigns, recipients, sent, delivered, read, replied, failed;

  /// Campaigns that have not gone out (scheduled, waiting, rejected…).
  int get notSent => allCount - campaigns;
}

/// The date a list row should show, saying WHICH date it is. A bare date
/// under a cancelled campaign read as "it went out then" (QA-30).
String campaignWhen(Broadcast b, {DateTime? now}) {
  final created = shortDay(b.createdAt);
  final at = b.scheduledAt;
  return switch (b.status) {
    'scheduled' when at != null => 'Goes out ${_dayTime(at)}',
    'pending_approval' when at != null =>
      'Waiting for approval · for ${_dayTime(at)}',
    'pending_approval' => 'Waiting for approval · created $created',
    'rejected' => 'Rejected · created $created',
    'cancelled' => 'Cancelled · created $created',
    'draft' => 'Draft · created $created',
    'queued' => 'Starting · created $created',
    _ => 'Sent ${shortDay(at ?? b.createdAt)}',
  };
}

String _dayTime(DateTime t) {
  final l = t.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  final m = l.minute.toString().padLeft(2, '0');
  return '${shortDay(l)}, $h:$m ${l.hour < 12 ? 'AM' : 'PM'}';
}

/// Recipients of a FINISHED campaign that were neither accepted by WhatsApp
/// nor counted as failed (QA-08, 1.6.2 retest: "9 recipients, 8 sent, 0
/// failed" left one unaccounted for). Skipped recipients land here, and so
/// does any drift between the counters and the recipient rows. Shown as its
/// own row so the funnel always adds up. 0 while a campaign is still going
/// out, when the gap is simply "not yet".
int notSentOf(Broadcast b) {
  if (b.status != 'sent' && b.status != 'failed' && b.status != 'cancelled') {
    return 0;
  }
  final gap = b.total - b.sent - b.failed;
  return gap > 0 ? gap : 0;
}
