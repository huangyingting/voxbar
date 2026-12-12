// React.js-style pure presentational component library for VoxBar.
//
// Every widget exported here follows strict Props-Down / Callbacks-Up:
// - Zero imports of `AppState` or persistence/network services.
// - Consumes only immutable values, theme tokens (VoxbarColors), and
//   callbacks so every component is trivially testable, reusable, and
//   consistent across Windows, Linux, macOS, iOS, and Android.
export 'vb_controls.dart';
export 'vb_device_benchmark_card.dart';
export 'vb_layout.dart';
export 'vb_meeting_detector_banner.dart';
export 'vb_modal.dart';
export 'vb_model_status_pill.dart';
export 'vb_primitives.dart';
export 'vb_session_controls.dart';
export 'vb_tokens.dart';
export 'vb_markdown_text.dart';
