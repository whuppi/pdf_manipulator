// Runs all tests through the native FFI path.
// Same tests run on web via web_opfs/jspi/atomics_runner_test.dart.

@TestOn('!browser')
library;

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/handwritten.dart';
import '../../harness/test_source_sink.dart';

import '../core/pdf_doc_battery.dart';
import '../core/pdf_editor_battery.dart';
import '../core/pdf_form_battery.dart';
import '../core/pdf_fonts_battery.dart';
import '../core/pdf_form_encoding_battery.dart';
import '../core/pdf_held_sources_battery.dart';
import '../core/pdf_kept_encryption_battery.dart';
import '../core/pdf_lzw_battery.dart';
import '../core/pdf_names_battery.dart';
import '../core/pdf_merge_battery.dart';
import '../core/pdf_page_numbers_battery.dart';
import '../core/pdf_builder_battery.dart';
import '../core/pdf_standalone_battery.dart';
import '../core/pdf_sugar_battery.dart';
import '../core/pdf_one_shot_battery.dart';
import '../core/pdf_render_battery.dart';
import '../core/pdf_determinism_battery.dart';
import '../core/pdf_abort_battery.dart';
import '../core/pdf_cancel_battery.dart';
import '../core/pdf_combinator_cancel_battery.dart';
import '../core/pdf_input_lifetime_battery.dart';
import '../core/pdf_lifecycle_battery.dart';
import '../core/pdf_source_failure_battery.dart';
import '../core/pdf_instance_battery.dart';
import '../core/pdf_lane_protocol_battery.dart';
import '../core/pdf_runtime_safety_battery.dart';
import '../core/pdf_executor_battery.dart';
import '../stress/pdf_doc_stress_battery.dart';
import '../stress/pdf_editor_stress_battery.dart';
import '../stress/pdf_sugar_stress_battery.dart';
import '../stress/pdf_standalone_stress_battery.dart';
import '../stress/pdf_builder_stress_battery.dart';
import '../stress/pdf_instance_stress_battery.dart';
import '../platform/native/native_exit_battery.dart';
import '../platform/native/native_file_input_battery.dart';
import '../platform/native/native_finalizer_battery.dart';
import '../platform/native/native_lane_protocol_battery.dart';
import '../platform/native/native_pdfa_contract_battery.dart';
import '../platform/native/native_stale_answer_battery.dart';
import '../../harness/timeouts.dart';

void main() {
  late Pdf pdf;
  var booted = false;

  test('engine init', () {
    pdf = Pdf();
    booted = true;
  }, timeout: t(2));

  test('verify I/O mode is native', () async {
    final doc = await pdf.open(PdfInput(src(minimalPdf)));
    addTearDown(doc.dispose);
    await doc.dispose();
    expect(pdf.ioMode, PdfIoMode.native);
  }, timeout: t(1));

  // A --name filter can skip 'engine init' — only dispose what booted.
  tearDownAll(() => booted ? pdf.dispose() : null);

  // Core tests
  registerDocTests(() => pdf);
  registerEditorTests(() => pdf);
  registerFormEncodingTests(
    () => pdf,
    createPdfWithFonts: (fonts) => Pdf(config: PdfConfig(fonts: fonts)),
  );
  registerHeldSourceTests(() => pdf);
  registerFontsTests(
    () => pdf,
    createPdfWithFonts: (fonts) => Pdf(config: PdfConfig(fonts: fonts)),
  );
  registerKeptEncryptionTests(() => pdf);
  registerLzwTests(() => pdf);
  registerNamesTests(() => pdf);
  registerMergeTests(() => pdf);
  registerPageNumberTests(() => pdf);
  registerFormTests(() => pdf);
  registerBuilderTests(() => pdf);
  registerStandaloneTests(() => pdf);
  registerSugarTests(() => pdf);
  registerOneShotTests(() => pdf);
  registerRenderTests(() => pdf);
  registerDeterminismTests(() => pdf);
  registerCancelTests(() => pdf);
  registerCombinatorCancelTests(() => pdf);
  registerAbortTests(() => pdf);
  registerLifecycleTests(() => Pdf());
  registerInputLifetimeTests(() => Pdf());
  registerSourceFailureTests(() => pdf);
  registerNativeFileInputTests(() => pdf);
  registerInstanceTests(() => Pdf());
  registerRuntimeSafetyTests();
  registerExecutorTests(
    ({fonts = const PdfFonts()}) => Pdf(config: PdfConfig(fonts: fonts)),
  );
  registerLaneProtocolTests();

  // Stress tests
  registerDocStressTests(() => pdf);
  registerEditorStressTests(() => pdf);
  registerSugarStressTests(() => pdf);
  registerStandaloneStressTests(() => pdf);
  registerBuilderStressTests(() => pdf);
  registerInstanceStressTests(() => Pdf());

  // Native-only platform tests
  registerNativeExitTests();
  registerNativeFinalizerTests();
  registerNativeStaleAnswerTests();
  registerNativePdfaContractTests(() => pdf);
  registerNativeLaneProtocolTests();
}
