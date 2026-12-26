"""Exercise recovery on synthetic data without touching real missions."""
import copy
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from bridge import project_checkpoint, project_resume, project_planner
from bridge.project_orchestrator import task_identifier

class Replan(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.enterContext(patch.object(project_checkpoint, 'ROOT', Path(self.tmp.name)))
        self.mid = 'TEST-12345'
        self.base = 'a' * 40
        plan = project_planner.validate_plan([
            {'id': 'a', 'instruction': 'one'},
            {'id': 'b', 'instruction': 'two', 'depends_on': ['a']},
        ])
        plan['a'].update(status='failed', attempts=3, errors=['TimeoutError (-) at ollama_probe.py:51 (request)'] * 3)
        plan['b']['status'] = 'blocked'
        integration = dict(base=self.base, commit=self.base, local_only=True)
        common = dict(status='failed', mission_id=self.mid, summary=project_planner.summarize(plan), total_attempts=3, tasks=plan)
        self.state = dict(mission_id=self.mid, stage='recovery_required', technical_failures=5,
                          dispatch_mode='decomposed', cmr_local=1, integration_origin=self.base,
                          task_plan=plan, task_bases={task_identifier(self.mid, 'a'): self.base},
                          consolidated_report=copy.deepcopy(common),
                          integration_report=dict(copy.deepcopy(common), integration=integration),
                          finalization_report=dict(copy.deepcopy(common), integration=integration, publication_blocked=True))
        self.mission = dict(id=self.mid, project='cmr47')
        self.enterContext(patch('bridge.project_resume.get'))
        self.enterContext(patch('bridge.project_resume.project_node.approved', return_value=True))
        self.ref = self.enterContext(patch('bridge.project_integration.current_commit', return_value=self.base))

    def test_replan_preserves_original_and_creates_new_scope(self):
        before = copy.deepcopy(self.state)
        result = project_resume.replan_legacy(self.mission, self.state)
        self.assertEqual(self.state, before)
        self.assertNotIn('task_plan', result)
        self.assertNotEqual(task_identifier(self.mid, 'a'), task_identifier(self.mid + ':' + result['task_epoch'], 'a'))

    def test_ref_and_completed_task_are_never_discarded(self):
        self.ref.return_value = 'b' * 40
        with self.assertRaises(PermissionError):
            project_resume.replan_legacy(self.mission, self.state)
        self.ref.return_value = self.base
        self.state['task_plan']['b']['status'] = 'completed'
        with self.assertRaises(PermissionError):
            project_resume.replan_legacy(self.mission, self.state)

    def test_child_checkpoint_blocks_unsafe_replan(self):
        child = project_checkpoint.ROOT / (task_identifier(self.mid, 'a') + '.json')
        child.write_text(json.dumps({'mission_id': child.stem, 'programming_completed': True}))
        with self.assertRaises(PermissionError):
            project_resume.replan_legacy(self.mission, self.state)

if __name__ == '__main__':
    unittest.main()
