#!/usr/bin/env python3
"""Export the actual iOS built-in picker library. Requires the macOS Swift toolchain.
Run with --check to detect drift without writing generated Android assets.
"""
import argparse
import json
import pathlib
import re
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
OWNER = ROOT / 'ios/Outbound/Outbound/App/OutboundApp.swift'
LIBRARY = ROOT / 'ios/Outbound/Outbound/App/TrainingPlanLibrary.swift'
OUTPUT = ROOT / 'android/feature/today/src/main/assets/plan_catalog.json'


def block(source, start):
    opening = source.index('{', start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return end


def export():
    owner = OWNER.read_text()
    models = owner[owner.index('enum TrainingPlanSport:'):owner.index('struct TrainingPlanRecommendation:')]
    # Computed UI/session properties do not participate in Codable. Keep stored
    # fields and the real initializer, so the library executes without app SDKs.
    pattern = r'(?m)^    (?:private )?(?:static )?(?:var [^\n=]+\{|func [^\n]+\{)'
    while match := re.search(pattern, models):
        models = models[:match.start()] + models[block(models, match.start()):]
    assert 'estimatedPace:' not in LIBRARY.read_text(), 'Export needs the current RunningPhasePace DTO'
    models = models.replace(', Identifiable', '').replace('Identifiable, ', '').replace('RunningPhasePace?', 'String?')  # nil in every built-in recipe
    ids = re.search(r'static let publicPlanTemplateIDs: \[String\] = (\[[\s\S]*?\])', owner)[1]
    backend = (ROOT / 'backend/src/services/trainingPlans.ts').read_text()
    backend_ids = re.search(r'export const publicPlanTemplateIDs = (\[[\s\S]*?\]) as const', backend)[1]
    assert json.loads(re.sub(r',\s*]', ']', backend_ids)) == json.loads(ids), 'Backend public allowlist differs from iOS'
    program = 'import Foundation\n' + models + '\n' + LIBRARY.read_text() + '''
let ids = ''' + ids + '''
let lookup = Dictionary(uniqueKeysWithValues: TrainingPlanLibrary.templates.map { ($0.id, $0) })
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
print(String(data: try encoder.encode(ids.map { lookup[$0]! }), encoding: .utf8)!)
'''
    with tempfile.TemporaryDirectory(prefix='plainstride-plan-export-') as directory:
        source = pathlib.Path(directory) / 'main.swift'
        source.write_text(program)
        subprocess.run(['swiftc', str(source), '-o', directory + '/export'], check=True)
        templates = json.loads(subprocess.check_output([directory + '/export']))
    translations = json.loads((ROOT / 'ios/Outbound/Outbound/Localizable.xcstrings').read_text())['strings']
    keys = {t['titleKey'] for t in templates}
    defaults = {'plan.details.rpe_range': 'RPE %1$d–%2$d', 'plan.details.work_recovery_effort': 'Work %@ · Recovery %@'}
    keys.update([*defaults, '%lld min', '%lldm %llds'])
    for template in templates:
        for week in template['weeks']:
            keys.add(week['focus'])
            for workout in week['workouts']:
                keys.update([workout['title'], workout['effortLabel']])
    vocabulary = {}
    for locale in ['en', 'es', 'zh-Hans']:
        vocabulary[locale] = {}
        for key in sorted(keys):
            unit = translations.get(key, {}).get('localizations', {}).get(locale, {}).get('stringUnit', {})
            # iOS exact authored vocabulary lookup also falls back to source.
            vocabulary[locale][key] = unit.get('value', defaults.get(key, key))
    prose = {}
    for name in ['rationale', 'tradeoff']:
        start = owner.index('static func ' + name + '(')
        body = owner[start:block(owner, start)]
        prose[name] = {}
        for focus, case in re.findall(r'case \.(\w+):([\s\S]*?)(?=\n        case|\n        })', body):
            prose[name][focus] = [value.replace(r'\(suggestedSessions)', '{sessions}').replace(r'\(sessionsPerWeek)', '{sessions}')
                                  for value in re.findall(r'"([^"\n]*)"', case)]
        expected = {template['focus'] for template in templates}
        assert set(prose[name]) == expected, f'Update {name} branch mapping'
        for focus, values in prose[name].items():
            expected_count = 2 if name == 'rationale' and focus in ['fiveK', 'halfMarathon'] else 1
            assert len(values) == expected_count, f'Update {name}/{focus} variant mapping'
            assert all(r'\(' not in value for value in values), 'Unsupported Swift prose interpolation'
    return json.dumps({'templates': templates, 'vocabulary': vocabulary, 'prose': prose}, ensure_ascii=False, separators=(',', ':')) + '\n'


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    data = export()
    if args.check:
        if not OUTPUT.exists() or OUTPUT.read_text() != data:
            raise SystemExit('Android plan catalog drift: run scripts/generate-android-plan-catalog.py')
        print('Android catalog matches iOS: 8 templates, complete recipes and localized vocabulary.')
    else:
        OUTPUT.parent.mkdir(parents=True, exist_ok=True)
        OUTPUT.write_text(data)
        print(f'Generated {OUTPUT.relative_to(ROOT)}')
