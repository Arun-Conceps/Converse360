import 'package:flutter_test/flutter_test.dart';
import 'package:converse360/screens/c2/ai_models_screen.dart';

void main() {
  test('parses a catalogue entry and labels it', () {
    final m = AiModel.fromJson({
      'alias': 'converse-06',
      'label': 'Converse 06',
      'name': 'Flow',
      'tagline': 'Permissioned actions',
      'status': 'upgrade',
      'tool_policy': 'permissioned',
    });
    expect('${m.label} ${m.name}', 'Converse 06 Flow');
    expect(aiStatusLabel(m.status), 'Upgrade');
    expect(toolPolicyLabel(m.toolPolicy), contains('actions'));
  });

  test('unknown status reads as coming soon, never as included', () {
    expect(aiStatusLabel('weird'), 'Coming soon');
    expect(AiModel.fromJson({'alias': 'converse-01'}).status, 'coming_soon');
  });
}
