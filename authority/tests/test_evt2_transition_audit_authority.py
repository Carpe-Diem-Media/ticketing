import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def contract(doc, version):
    return json.loads((ROOT / 'contracts' / doc / 'extracted' / f'{doc}_Contract_v{version}.json').read_text())


def test_audit_schema_and_classification():
    evt = contract('EVT-2', '3.2.2')
    audit = next(r for r in evt['data_model']['resources'] if r['name'] == 'EventAuditEntry')
    fields = {a['name']: a for a in audit['attributes']}
    expected = {
        'audit_id': ('uuid_v7', False, 'c1'), 'org_id': ('uuid_v7', False, 'c1'),
        'event_id': ('uuid_v7', False, 'c1'), 'contract_id': ('string', False, 'c1'),
        'action': ('string', False, 'c1'), 'resource_id': ('uuid_v7', False, 'c1'),
        'from_state': ('string', False, 'c1'), 'to_state': ('string', False, 'c1'),
        'lock_version_before': ('int32', False, 'c1'), 'lock_version_after': ('int32', False, 'c1'),
        'occurred_at_utc': ('utc_datetime_usec', False, 'c1'), 'actor_id': ('uuid_v7', False, 'c2'),
        'actor_kind': ('string', False, 'c1'), 'actor_role': ('string', True, 'c2'),
        'request_id': ('string', False, 'c1'), 'trace_id': ('string', False, 'c1'),
        'reason_code': ('string', True, 'c2'), 'reason_text': ('string', True, 'c2'),
        'metadata': ('jsonb', False, 'c2'), 'created_at_utc': ('utc_datetime_usec', False, 'c1'),
        'expires_at_utc': ('utc_datetime_usec', False, 'c1'), 'legal_hold': ('boolean', False, 'c1'),
        'legal_hold_reason': ('string', True, 'c2'), 'legal_hold_set_at_utc': ('utc_datetime_usec', True, 'c2'),
    }
    assert set(fields) == set(expected)
    for name, (typ, nullable, cls) in expected.items():
        assert (fields[name]['type'], fields[name]['nullable']) == (typ, nullable)
        assert fields[name]['metadata'] == {'data_class': cls, 'retention_profile': 'p2_audit_evidence'}
    assert fields['actor_kind']['one_of'] == ['human', 'service', 'system']
    assert fields['legal_hold']['default'] is False
    sm = contract('SM-0', '1.3.1')
    assert set(sm['transition_audit']['required_fields']) <= set(fields) | {'action_id'}


def test_atomicity_retention_and_narrow_exceptions():
    evt = contract('EVT-2', '3.2.2')
    rules = evt['transition_audit_authority']
    assert all(term in rules[0] for term in ('exactly one', 'same transaction', 'roll back', 'Denied, invalid, stale and losing', 'MUST NOT be enqueued'))
    assert all(term in rules[2] for term in ('OrgRoleAssignment', 'same transaction', 'MUST NOT set actor_role'))
    assert all(term in rules[5] for term in ('1825 days', 'Legal hold overrides expiry', 'not this primary record'))
    assert all(term in rules[6] for term in ('scheduled retention job', 'set and clear legal hold', 'before real tenant use', 'MUST NOT be reported satisfied'))
    assert all(term in rules[7] for term in ('publish_event and open_occurrence_sales only', 'wrong source state', 'stale compare', 'bare ERR_PRECONDITION', 'SM_STALE_RECORD', 'conflict_is', 'No other LOCKS-1 result changes'))
    assert all(term in rules[8] for term in ('exactly event_id and version', 'emits no event', 'do not narrow'))
    for name in ('publish_event', 'open_occurrence_sales'):
        assert any('one EventAuditEntry' in r and 'roll back' in r for r in evt['domain_actions'][name]['validation_rules'])
    assert 'outbox_event' not in evt['domain_actions']['open_occurrence_sales']
    locks = contract('LOCKS-1', '3.0.1')['lock_primitives']['preferred'][3]['rules']
    assert locks['conflict_is']['subcode'] == 'LOCKS_OPTIMISTIC_CONFLICT'
    assert 'Only for EVT-2.publish_event and EVT-2.open_occurrence_sales' in locks['tick124_exception']
    sm = contract('SM-0', '1.3.1')
    assert 'SM_STALE_RECORD' in sm['data_model']['constraints'][3]
    assert 'bare ERR_PRECONDITION' in sm['data_model']['constraints'][3]
    deps = {d['doc_id']: d['min_version'] for d in evt['dependencies']}
    assert deps['LOCKS-1'] == '3.0.1' and deps['SM-0'] == '1.3.1'


def test_paired_gates_reject_missing_audit_field_and_weakened_stale_rule():
    import copy

    evt = contract('EVT-2', '3.2.2')
    gates = json.loads((ROOT / 'contracts' / 'EVT-2' / 'extracted' / 'EVT-2_Test_Gates_v3.2.2.json').read_text())

    def gate_accepts(document, gate_id):
        gate = next(item for item in gates['gates'] if item['id'] == gate_id)
        for assertion in gate['assertions']:
            details = assertion['details']
            value = document
            for part in details['json_pointer'].strip('/').split('/'):
                value = value[int(part)] if isinstance(value, list) else value[part]
            if value != details['equals']:
                return False
        return True

    assert gate_accepts(evt, 'EVT2-TRANSITION-AUDIT-SCHEMA')
    assert gate_accepts(evt, 'EVT2-TRANSITION-PRECEDENCE')
    missing = copy.deepcopy(evt)
    missing['data_model']['resources'][6]['attributes'] = [
        a for a in missing['data_model']['resources'][6]['attributes'] if a['name'] != 'actor_role'
    ]
    assert not gate_accepts(missing, 'EVT2-TRANSITION-AUDIT-SCHEMA')
    weakened = copy.deepcopy(evt)
    weakened['transition_audit_authority'][7] = 'All stale comparisons return ERR_PRECONDITION.'
    assert not gate_accepts(weakened, 'EVT2-TRANSITION-PRECEDENCE')
