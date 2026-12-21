/// The models the app offers. All are openly downloadable (no Hugging Face
/// login) and Apache-2.0 licensed, so the app can fetch them on first run and
/// ship on the stores without extra license screens.
///
/// Sizes are approximate (Q4_K_M quantization) and only used for the
/// "about 1.3 GB" label and the free-space hint. The real size comes from the
/// server when the download starts.
library;

class ModelInfo {
  const ModelInfo({
    required this.id,
    required this.name,
    required this.tagline,
    required this.uri,
    required this.approxBytes,
    required this.minRamGb,
    required this.license,
    required this.speed,
    required this.quality,
    required this.params,
    this.accuracy = '',
    this.optIn = false,
  });

  /// Stable id persisted in settings. Never change it for a shipped model.
  final String id;
  final String name;
  final String tagline;

  /// A llamadart model source: `hf://owner/repo/file.gguf` or an https URL.
  final String uri;
  final int approxBytes;

  /// Total device RAM (GB) below which the model is likely to be killed by
  /// the OS or be painfully slow.
  final int minRamGb;
  final String license;

  /// 1–5, for the meters on the model cards.
  final int speed;
  final int quality;

  /// An honest note on how often the model gets things wrong, shown on its
  /// card so people know how far to trust its answers.
  final String accuracy;

  /// Never recommended by default: only for people who choose it (big
  /// download, slow). Phones without enough memory see a warning on it.
  final bool optIn;

  /// e.g. "Qwen 3.5 · 0.8B".
  final String params;

  String get sizeLabel => formatBytes(approxBytes);
}

/// Models too small to think usefully: they loop instead of answering, so
/// they always answer directly.
const Set<String> noThinkingModels = <String>{'qwen3.5-0.8b-q4km'};

const List<ModelInfo> modelCatalog = <ModelInfo>[
  ModelInfo(
    id: 'qwen3.5-0.8b-q4km',
    name: 'Quick',
    tagline: 'Instant answers. Runs on almost any phone.',
    params: 'Qwen 3.5 · 0.8B',
    speed: 5,
    quality: 2,
    uri: 'hf://unsloth/Qwen3.5-0.8B-GGUF/Qwen3.5-0.8B-Q4_K_M.gguf',
    approxBytes: 533 * 1000 * 1000,
    minRamGb: 3,
    license: 'Apache 2.0',
    accuracy:
        'Often wrong on maths, logic and facts. Fine for chat and simple '
        'questions; check anything that matters.',
  ),
  ModelInfo(
    id: 'qwen3.5-2b-q4km',
    name: 'Balanced',
    tagline: 'Smarter replies, still quick on most phones.',
    params: 'Qwen 3.5 · 2B',
    speed: 4,
    quality: 3,
    uri: 'hf://unsloth/Qwen3.5-2B-GGUF/Qwen3.5-2B-Q4_K_M.gguf',
    approxBytes: 1300 * 1000 * 1000,
    minRamGb: 4,
    license: 'Apache 2.0',
    accuracy:
        'Makes mistakes on multi-step maths, puzzles and facts. Check '
        'anything important.',
  ),
  ModelInfo(
    id: 'qwen3.5-4b-q4km',
    name: 'Smart',
    tagline: 'Great answers. For phones with 8 GB of memory.',
    params: 'Qwen 3.5 · 4B',
    speed: 3,
    quality: 4,
    uri: 'hf://unsloth/Qwen3.5-4B-GGUF/Qwen3.5-4B-Q4_K_M.gguf',
    approxBytes: 2800 * 1000 * 1000,
    minRamGb: 8,
    license: 'Apache 2.0',
    accuracy:
        'Right most of the time, but can still slip on tricky maths and '
        'facts. Check important answers.',
  ),
  ModelInfo(
    id: 'qwen3.5-9b-q4km',
    name: 'Expert',
    tagline:
        'The best answers Echo can give. For phones with 12 GB of '
        'memory.',
    params: 'Qwen 3.5 · 9B',
    speed: 2,
    quality: 5,
    uri: 'hf://unsloth/Qwen3.5-9B-GGUF/Qwen3.5-9B-Q4_K_M.gguf',
    approxBytes: 5680 * 1000 * 1000,
    minRamGb: 12,
    license: 'Apache 2.0',
    optIn: true,
    accuracy:
        'The most accurate, but still not perfect. About half as fast as '
        'Smart, and the phone may get warm on long answers.',
  ),
];

/// The small model that makes past-chat search understand meaning rather
/// than match words. Optional: without it Echo searches by keywords.
/// nomic-embed-text v1.5, Apache 2.0, 137M parameters.
const ModelInfo searchModel = ModelInfo(
  id: 'nomic-embed-text-v1.5-q8',
  name: 'Chat search',
  tagline: 'Finds earlier chats by meaning, not just matching words.',
  params: 'nomic-embed-text v1.5 · 137M',
  speed: 5,
  quality: 3,
  uri: 'hf://nomic-ai/nomic-embed-text-v1.5-GGUF/nomic-embed-text-v1.5.Q8_0.gguf',
  approxBytes: 146 * 1000 * 1000,
  minRamGb: 2,
  license: 'Apache 2.0',
);

/// Echo's offline voice model: Qwen3-ASR 0.6B (Apache 2.0) and the audio
/// projector it needs, the pair llamadart tests against. Optional: without
/// it, voice input uses the phone's own recognizer.
const ModelInfo voiceModel = ModelInfo(
  id: 'qwen3-asr-0.6b-q8',
  name: 'Offline voice',
  tagline: 'Turns speech into text without leaving the phone.',
  params: 'Qwen3-ASR · 0.6B',
  speed: 4,
  quality: 4,
  uri: 'hf://ggml-org/Qwen3-ASR-0.6B-GGUF/Qwen3-ASR-0.6B-Q8_0.gguf',
  approxBytes: 800 * 1000 * 1000,
  minRamGb: 4,
  license: 'Apache 2.0',
);

const ModelInfo voiceProjector = ModelInfo(
  id: 'qwen3-asr-0.6b-mmproj-q8',
  name: 'Offline voice (audio encoder)',
  tagline: 'Part of the offline voice model.',
  params: 'Qwen3-ASR · audio encoder',
  speed: 4,
  quality: 4,
  uri: 'hf://ggml-org/Qwen3-ASR-0.6B-GGUF/mmproj-Qwen3-ASR-0.6B-Q8_0.gguf',
  approxBytes: 220 * 1000 * 1000,
  minRamGb: 4,
  license: 'Apache 2.0',
);

/// Downloads that aren't chat models.
const List<ModelInfo> helperModels = <ModelInfo>[
  searchModel,
  voiceModel,
  voiceProjector,
];

/// What the agent needs to pick a model: the downloaded ones and where
/// each file is.
abstract class ModelShelf {
  List<ModelInfo> get installedModels;
  String? pathFor(String id);
}

ModelInfo? modelById(String? id) {
  for (final ModelInfo m in modelCatalog) {
    if (m.id == id) return m;
  }
  return null;
}

/// The largest model the device can comfortably run. With unknown RAM, the
/// smallest model is the safe pick.
ModelInfo recommendedModel(double? ramGb) {
  if (ramGb == null) return modelCatalog.first;
  ModelInfo best = modelCatalog.first;
  for (final ModelInfo m in modelCatalog) {
    if (m.optIn) continue;
    // Phones report a little less than their marketed RAM (8 GB → ~7.4 GB).
    if (ramGb + 0.75 >= m.minRamGb) best = m;
  }
  return best;
}

/// Whether a phone with [ramGb] of memory can run [m]. Unknown memory
/// counts as enough, so a phone that doesn't report it isn't locked out.
bool canRun(ModelInfo m, double? ramGb) =>
    ramGb == null || ramGb + 0.75 >= m.minRamGb;

/// Why a model is greyed out on this phone.
String needsMemory(ModelInfo m, double ramGb) =>
    'Needs a phone with ${m.minRamGb} GB of memory. Yours has '
    '${marketedRamGb(ramGb)} GB.';

/// The RAM figure printed on the box, from what the OS reports.
int marketedRamGb(double reportedGb) => (reportedGb + 0.6).round();

String formatBytes(int bytes) {
  if (bytes >= 1000 * 1000 * 1000) {
    return '${(bytes / (1000 * 1000 * 1000)).toStringAsFixed(1)} GB';
  }
  return '${(bytes / (1000 * 1000)).round()} MB';
}
