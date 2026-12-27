import hashlib
import json
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
DOCS = ('IAM-1', 'TEN-1', 'DATA-1', 'LOCKS-1', 'EVT-2', 'OBQC-1')


def artifacts(doc):
    directory = ROOT / 'contracts' / doc / 'extracted'
    contract, = directory.glob(f'{doc}_Contract_v*.json')
    gates, = directory.glob(f'{doc}_Test_Gates_v*.json')
    return json.loads(contract.read_text()), json.loads(gates.read_text())


def pointer(value, path):
    for component in path.lstrip('/').split('/'):
        component = component.replace('~1', '/').replace('~0', '~')
        value = value[int(component)] if isinstance(value, list) else value[component]
    return value


@pytest.mark.parametrize('doc', DOCS)
def test_all_paired_pointer_assertions_match(doc):
    contract, gates = artifacts(doc)
    count = 0
    for gate in gates['gates']:
        for assertion in gate.get('assertions', []):
            details = assertion.get('details', {})
            if assertion.get('type') != 'json_pointer_equals':
                continue
            document = {'contract': contract, 'test_gates': gates}.get(details.get('artifact_kind'))
            if document is None or 'json_pointer' not in details:
                continue
            assert pointer(document, details['json_pointer']) == details.get('equals', details.get('expected')), gate['id']
            count += 1
    assert count


def test_fence_order_and_example_are_stable():
    locks, gates = artifacts('LOCKS-1')
    assert locks['lock_ordering']['canonical_order'][:4] == ['authorization_fence', 'tenant_root', 'event', 'event_occurrence']
    assert 'authorization_fence' in locks['lock_keying']['canonical_namespaces']
    fence = locks['authorization_fence']
    org = '00000000-0000-7000-8000-000000000001'
    session = '00000000-0000-7000-8000-000000000002'
    canonical = f'{org}|authorization_fence|session:{session.encode().hex()}'
    assert canonical in fence['example']
    assert int.from_bytes(hashlib.sha256(canonical.encode('utf-8')).digest()[:8], 'big', signed=True) == -4970345056818772741
    assert '-4970345056818772741' in fence['example']
    principal = '00000000-0000-7000-8000-000000000003'
    action = 'provisioning.admission.execute'
    platform_key = f'{org}|authorization_fence|platform_action:{principal.encode().hex()}:{action.encode().hex()}'
    assert platform_key in fence['platform_action_example']
    assert int.from_bytes(hashlib.sha256(platform_key.encode()).digest()[:8], 'big', signed=True) == 3793374658059072013
    for term in ('identical strings and hashes', 'no version is encoded', 'ascending UTF-8 byte order'):
        assert term in fence['key_encoding']
    for term in ('full independently authorized affected tenant set', 'No new tenantless domain lookup', 'fail qualification'):
        assert term in fence['multi_org']
    assert any(g['id'] == 'LOCKS-1-TICK137-P02-R' for g in gates['gates'])


def test_transient_permit_has_independent_maintenance_and_no_authority_after_end():
    data, _ = artifacts('DATA-1')
    permit = data['retention']['transaction_authorization_permit']
    assert 'not required as security evidence' in permit['classification']
    for term in ('60 seconds', 'transaction end', '24 hours', 'orphaned'):
        assert term in permit['lifecycle']
    for term in ('before the first permit', 'independent of the admission ledger', 'No hard purge', 'tenantless scan', 'hold'):
        assert term in permit['maintenance']


def test_committed_worker_evidence_and_approval_roles_remain_distinct():
    queue, _ = artifacts('OBQC-1')
    iam, _ = artifacts('IAM-1')
    ten, _ = artifacts('TEN-1')
    assert 'Queue metadata alone MUST NOT' in queue['protected_committed_producer_evidence']['requirement']
    assert 'Only the owner may revoke' in ten['retention_organization_admission']['approval_and_scope']
    assert 'designated human platform security reviewer' in iam['platform_provisioning_authorization']['hold']
    assert 'before tenant access' in iam['protected_authorization_sources']['authentication_and_scope']


def acceptance_cases(doc, gate_id):
    _, gates = artifacts(doc)
    gate, = (g for g in gates['gates'] if g['id'] == gate_id)
    return '\n'.join(case for a in gate['assertions'] if a['type'] == 'acceptance_criteria'
                     for case in a['details']['criteria'])


def test_platform_fence_uses_shared_iam_grant_binding():
    iam, _ = artifacts('IAM-1')
    locks, _ = artifacts('LOCKS-1')
    bindings = iam['platform_provisioning_authorization']['human_action_bindings']
    grant = 'provisioning.approval_hold.manage'
    actions = bindings[grant]
    assert len(actions) == 2
    assert 'IAM-1 grant binding key' in locks['authorization_fence']['kinds']['platform_action']
    cases = acceptance_cases('LOCKS-1', 'LOCKS-1-TICK137-P02-R')
    assert grant in cases and all(action in cases for action in actions)
    assert 'same exclusive fence' in cases


def test_worker_delivery_follows_producer_commit():
    cases = acceptance_cases('OBQC-1', 'OBQC-1-TICK137-P02-A')
    assert 'enqueue, reread and binding roll back together' in cases
    assert 'Only after producer commit' in cases
    assert 'separate worker transaction' in cases
    assert 'binding and delivery still succeed in the existing role and transaction' not in cases


def test_grant_replay_preserves_original_issuance_and_revocation():
    iam, _ = artifacts('IAM-1')
    lifecycle = iam['platform_action_grant_registry']['lifecycle']
    for term in ('most recent terminally revoked grant', 'fresh authorized instruction',
                 'only against its original issuance', 'without affecting a successor',
                 'Recheck current administrative authority on every retry'):
        assert term in lifecycle


def test_global_principal_exception_preserves_tenant_keys_and_order():
    locks, _ = artifacts('LOCKS-1')
    exception = locks['lock_keying']['platform_principal_exception']
    principal = '00000000-0000-7000-8000-000000000003'
    key = f'global|authorization_fence|platform_principal:{principal}'
    assert key in exception['example']
    assert int.from_bytes(hashlib.sha256(key.encode()).digest()[:8], 'big', signed=True) == exception['signed_int64']
    assert 'No exception applies to dedupe or idempotency' in exception['scope']
    assert 'global provisioning principal fences first and org-scoped fences second' in locks['lock_ordering']['rule']
    assert 'All tenant-scoped losses' in locks['authorization_fence']['multi_org']
