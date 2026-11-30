#!/usr/bin/env python3
"""Regression tests for mutation mapping and honest result classification."""
import argparse
import fcntl
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO
from unittest.mock import patch

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('audit', Path(__file__).with_name('test-audit.py'))
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)


class MutationMappingTests(unittest.TestCase):
    def mutation(self, before, after, line, column, operator='RelationalOperatorReplacement'):
        return {'snapshot': {'before': before, 'after': after}, 'position': {'line': line, 'column': column},
                'mutationOperatorId': operator}

    def test_operator_position_uses_utf8_columns_and_preserves_identical_neighbor(self):
        source = 'let title = "Привет"\nif a == b && c == d {}\n'.encode()
        m = self.mutation('==', '!=', 2, 6)
        self.assertEqual(audit.replacement(source, m), 'let title = "Привет"\nif a != b && c == d {}\n'.encode())

    def test_mismatched_ast_position_is_rejected_instead_of_searching_elsewhere(self):
        with self.assertRaises(ValueError):
            audit.replacement(b'if a == b {}', self.mutation('==', '!=', 1, 2))

    def test_invalid_coordinates_and_empty_tokens_are_rejected(self):
        for before, line, column in [('==', 0, 1), ('==', 1, 0), ('==', 3, 1),
                                     ('==', 1, 100), ('', 1, 1)]:
            with self.subTest(before=before, line=line, column=column), self.assertRaises(ValueError):
                audit.replacement(b'if a == b {}', self.mutation(before, '!=', line, column))

    def test_removal_is_anchored_at_end_of_selected_statement(self):
        source = b'    save()\n    save()\n'
        m = self.mutation('save()', 'removed line', 2, 11, 'RemoveSideEffects')
        self.assertEqual(audit.replacement(source, m), b'    save()\n    \n')

    def test_multiline_statement_removal_preserves_following_statement(self):
        source = b'    save(\n        value\n    )\n    next()\n'
        m = self.mutation('save( value )', 'removed line', 3, 6, 'RemoveSideEffects')
        self.assertEqual(audit.replacement(source, m), b'    \n    next()\n')

    def test_ternary_replaces_only_selected_expression(self):
        source = b'let a = yes ? first : second\n'
        m = self.mutation('yes ? first : second', 'yes ? second : first', 2, 1, 'SwapTernary')
        self.assertEqual(audit.replacement(source, m), b'let a = yes ? second : first\n')


class ClassificationTests(unittest.TestCase):
    def summary(self, failed=0, text=''):
        return {'totalTestCount': 2, 'passedTests': 2 - failed, 'failedTests': failed, 'skippedTests': 0,
                'testFailures': [{'failureText': text}] if text else [], 'runtimeWarnings': []}

    def test_assertion_failure_kills_mutant(self):
        for failure in ['XCTAssertEqual failed',
                        'Asynchronous wait failed: Exceeded timeout of 2 seconds, with unfulfilled expectations: "Navigation delays suspended".']:
            self.assertEqual(audit.classify(1, self.summary(1, failure), ''), 'killed')

    def test_success_survives(self):
        self.assertEqual(audit.classify(0, self.summary(), ''), 'survived')

    def test_timeout_and_compile_error_are_not_kills(self):
        self.assertEqual(audit.classify('timeout', None, ''), 'timeout')
        self.assertEqual(audit.classify('timeout', self.summary(1, 'XCTAssertEqual failed'), ''), 'timeout')
        self.assertEqual(audit.classify(1, None, '** TEST BUILD FAILED **'), 'compile-error')

    def test_failed_package_resolution_can_be_retried_after_the_cache_recovers(self):
        def run(command, cwd, log, timeout):
            log.write_text('** TEST BUILD FAILED **\n')
            results = log.parent / 'results'
            results.mkdir()
            (results / 'equinoxTests-Debug-build.log').write_text(
                'xcodebuild: error: Could not resolve package dependencies:\n' + 'resolver diagnostics\n' * 120)
            return 1, 0.1

        with tempfile.TemporaryDirectory() as directory, patch.object(audit, 'run', run):
            root = Path(directory)
            result = audit.evaluate(root / 'work', root / 'evidence', 'Debug', 'unit', 180)
            self.assertEqual(result['status'], 'infrastructure-error')

    def test_crash_or_runner_failure_is_not_a_kill(self):
        self.assertEqual(audit.classify(1, self.summary(1, 'Test runner crashed'), ''), 'infrastructure-error')
        self.assertEqual(audit.classify(1, self.summary(), ''), 'infrastructure-error')
        self.assertEqual(audit.classify(1, None, ''), 'infrastructure-error')

    def test_empty_skipped_or_warning_run_is_not_a_survivor(self):
        for key, value in [('totalTestCount', 0), ('skippedTests', 1), ('runtimeWarnings', ['layout warning']),
                           ('expectedFailures', 1), ('passedTests', 1)]:
            summary = self.summary()
            summary[key] = value
            self.assertEqual(audit.classify(0, summary, ''), 'infrastructure-error')

    def test_assertion_mixed_with_warning_or_expected_failure_is_not_a_kill(self):
        for key, value in [('runtimeWarnings', ['layout warning']), ('expectedFailures', 1)]:
            summary = self.summary(1, 'XCTAssertEqual failed')
            summary[key] = value
            self.assertEqual(audit.classify(1, summary, ''), 'infrastructure-error')

    def test_console_only_runtime_diagnostics_disqualify_successes_and_assertions(self):
        for warning in [
            'Bound preference AgendaSectionFramesKey tried to update multiple times per frame.',
            'onChange(of: Optional<Date>) action tried to update multiple times per frame.',
            'Picker: the selection "missing" is invalid and does not have an associated tag.',
            'Modifying state during view update, this will cause undefined behavior.',
            'Publishing changes from within view updates is not allowed.',
            'Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.',
            'SWIFT TASK CONTINUATION MISUSE: fetch() leaked its continuation without resuming it.',
            'Conflicting constraints detected: (',
            'Unable to simultaneously satisfy constraints.',
            'WARNING: ThreadSanitizer: data race (pid=33183)',
            'WARNING: ThreadSanitizer: Swift access race (pid=33351)',
            'FATAL: ThreadSanitizer: unexpected memory mapping',
            'ThreadSanitizer: reported 2 warnings'
        ]:
            # The warning may precede the final output tail printed by test.sh.
            log = warning + '\n' + 'normal test output\n' * 120
            with self.subTest(warning=warning):
                self.assertEqual(audit.runtime_diagnostics(log), [warning])
                self.assertEqual(audit.classify(0, self.summary(), log), 'infrastructure-error')
                self.assertEqual(audit.classify(1, self.summary(1, 'XCTAssertEqual failed'), log),
                                 'infrastructure-error')

    def test_crash_takes_precedence_over_other_test_assertions(self):
        summary = self.summary(2, 'XCTAssertEqual failed')
        summary['testFailures'].append({'failureText': 'Crash: xctest'})
        self.assertEqual(audit.classify(1, summary, ''), 'infrastructure-error')

    def test_evaluate_reads_native_log_before_classifying_shell_tail(self):
        def run(command, cwd, log, timeout):
            log.write_text('XCTAssertEqual failed (shell output tail)\n')
            results = log.parent / 'results'
            results.mkdir()
            (results / 'equinoxGraphicsTests-Debug-summary.json').write_text(
                json.dumps(self.summary(1, 'XCTAssertEqual failed')))
            (results / 'equinoxGraphicsTests-Debug.log').write_text(
                'Modifying state during view update\n' + 'normal test output\n' * 120)
            return 1, 0.1

        with tempfile.TemporaryDirectory() as directory, patch.object(audit, 'run', run):
            root = Path(directory)
            result = audit.evaluate(root / 'work', root / 'evidence', 'Debug', 'graphics', 180)
            self.assertEqual(result['status'], 'infrastructure-error')


class MutationSelectionTests(unittest.TestCase):
    def test_shared_build_configuration_invalidates_previous_results(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(audit, 'ROOT', Path(directory)):
            config = audit.ROOT / 'Project.xcconfig'
            config.write_text('ONLY_ACTIVE_ARCH = YES\n')
            first = audit.input_hashes([config.name], audit.ROOT)
            config.write_text('ONLY_ACTIVE_ARCH = NO\n')
            self.assertNotEqual(first, audit.input_hashes([config.name], audit.ROOT))

    def test_license_read_by_the_resource_test_invalidates_previous_results(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            license_file = root / 'LICENSE.txt'
            license_file.write_text('Bundled fixture license')
            previous = audit.input_hashes([license_file.name], root)
            license_file.write_text('Updated fixture license')
            self.assertNotEqual(previous, audit.input_hashes([license_file.name], root))

    def test_interrupted_snapshot_copy_leaves_no_partial_tree_for_resume(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(audit, 'ROOT', Path(directory)):
            folder = audit.ROOT / 'audit'
            folder.mkdir()
            (audit.ROOT / 'first').write_text('first')
            with self.assertRaises(FileNotFoundError):
                audit.prepare_snapshot(folder, ['first', 'second'], {'files': {}})
            self.assertFalse((folder / 'source').exists())
            (audit.ROOT / 'second').write_text('second')
            snapshot = audit.prepare_snapshot(folder, ['first', 'second'], {'files': {}})
            self.assertEqual((snapshot / 'second').read_text(), 'second')

    def test_resume_checks_cached_build_inputs_before_reusing_results(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(audit, 'ROOT', Path(directory)):
            root = audit.ROOT
            folder = root / 'audit'
            folder.mkdir()
            name = 'equinoxTests/CalendarTests.swift'
            (root / name).parent.mkdir()
            (root / name).write_text('original')
            manifest = {'files': audit.input_hashes([name], root)}
            snapshot = audit.prepare_snapshot(folder, [name], manifest)
            (snapshot / 'muter-mappings.json').write_text('{}')
            self.assertEqual(audit.prepare_snapshot(folder, [name], manifest), snapshot)
            cached = snapshot / name
            cached.write_text('weakened assertions')
            self.assertIsNone(audit.prepare_snapshot(folder, [name], manifest))
            cached.unlink()
            self.assertIsNone(audit.prepare_snapshot(folder, [name], manifest))
            cached.write_text('original')
            cached.with_name('Extra.swift').touch()
            (folder / 'results.json').write_text('previous results')
            with redirect_stdout(StringIO()):
                with audit.locked_snapshot(folder, [name], manifest) as fresh:
                    self.assertNotEqual(fresh.parent, folder)
                    self.assertEqual((fresh / name).read_text(), 'original')
                    self.assertFalse((fresh.parent / 'results.json').exists())
                with audit.locked_snapshot(folder, [name], manifest) as resumed:
                    self.assertEqual(resumed, fresh)
            self.assertEqual((folder / 'results.json').read_text(), 'previous results')

    def test_same_workspace_stays_locked_until_the_first_run_finishes(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            with audit.audit_lock(path), (path / 'audit.lock').open('a') as second:
                with self.assertRaises(BlockingIOError):
                    fcntl.flock(second, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with (path / 'audit.lock').open('a') as second:
                fcntl.flock(second, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_resume_retries_infrastructure_and_explicit_recheck_runs_again(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(audit, 'ROOT', Path(directory)):
            folder = audit.ROOT / 'audit'
            source = folder / 'source'
            source.mkdir(parents=True)
            (source / 'subject').write_text('a == b')
            mutation = {'id': 'one', 'filePath': 'subject', 'mutationOperatorId': 'RelationalOperatorReplacement',
                        'position': {'line': 1, 'column': 3}, 'snapshot': {'before': '==', 'after': '!='}}
            audit.write_json(folder / 'mutations.json', [mutation])
            audit.write_json(folder / 'results.json', {'one': {'status': 'infrastructure-error'}})
            args = argparse.Namespace(configuration='Debug', timeout=60, discover_only=False, limit=None, mutation_id=None)
            def evaluate(work, evidence, configuration, suite, timeout):
                return {'status': 'killed' if (work / 'subject').read_text() == 'a != b' else 'survived'}
            with patch.object(audit, 'source_files', return_value=[]), patch.object(audit, 'evaluate', side_effect=evaluate) as run, redirect_stdout(StringIO()):
                audit.run_mutations(args, argparse.ArgumentParser(), None, source, {})
                self.assertEqual(json.loads((folder / 'results.json').read_text())['one']['status'], 'killed')
                run.reset_mock()
                args.mutation_id = ['one']
                with self.assertRaises(SystemExit):  # A targeted run is never a complete audit.
                    audit.run_mutations(args, argparse.ArgumentParser(), None, source, {})
                self.assertEqual([call.args[1].name for call in run.call_args_list].count('one'), 1)

    def test_default_covers_every_discovered_mutation(self):
        mutations = [{'id': 'a'}, {'id': 'b'}, {'id': 'c'}]
        self.assertEqual(audit.select_mutations(mutations), mutations)
        self.assertEqual(audit.select_mutations(mutations, limit=2), mutations[:2])

    def test_followup_selects_exact_ids_once_in_discovery_order(self):
        mutations = [{'id': 'a'}, {'id': 'b'}, {'id': 'c'}]
        self.assertEqual(audit.select_mutations(mutations, mutation_ids=['c', 'a', 'c']),
                         [mutations[0], mutations[2]])

    def test_unknown_or_empty_followup_cannot_silently_run_nothing(self):
        for ids in [[], ['missing'], ['a', 'missing']]:
            with self.subTest(ids=ids), self.assertRaises(ValueError):
                audit.select_mutations([{'id': 'a'}], mutation_ids=ids)


if __name__ == '__main__':
    unittest.main()
