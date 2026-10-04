import 'dart:convert';

const researchActivities = <String, String>{
  'simulated_straw': '抽吸管模擬',
  'drinking': '喝水',
  'eating': '飲食',
  'touching_face': '摸臉',
  'yawning': '打哈欠',
  'brushing_teeth': '刷牙',
  'idle': '靜止',
  'other': '其他',
};
const researchPostures = <String, String>{
  'seated': '坐著',
  'standing': '站著',
  'walking': '走路',
  'other': '其他',
};
const researchHands = <String, String>{'left': '左手', 'right': '右手'};
const researchQualities = <String, String>{
  'pending': '尚未確認',
  'conforming': '符合流程',
  'nonconforming': '不符合流程',
};

class ResearchProfile {
  const ResearchProfile({
    this.participantId = '',
    this.dominantHand = '',
    this.wearingWrist = '',
  });
  final String participantId, dominantHand, wearingWrist;
  Map<String, dynamic> toJson() => {
    'participant_id': participantId,
    'dominant_hand': dominantHand,
    'wearing_wrist': wearingWrist,
  };
  factory ResearchProfile.fromJson(Map<String, dynamic> json) =>
      ResearchProfile(
        participantId: json['participant_id'] as String? ?? '',
        dominantHand: json['dominant_hand'] as String? ?? '',
        wearingWrist: json['wearing_wrist'] as String? ?? '',
      );
  String encode() => jsonEncode(toJson());
}

class ResearchSession {
  const ResearchSession({
    required this.id,
    this.participantId = '',
    this.activity = '',
    this.activityDescription = '',
    this.posture = '',
    this.dominantHand = '',
    this.wearingWrist = '',
    this.quality = 'pending',
    this.notes = '',
    this.simulatedCount,
    this.confirmed = false,
    this.createdAt,
    this.fileName,
    this.startUnix,
    this.endUnix,
    this.sampleCount = 0,
    this.samplingHz,
    this.sequenceGaps = 0,
    this.fileError,
    this.storageError,
  });
  final String id,
      participantId,
      activity,
      activityDescription,
      posture,
      dominantHand,
      wearingWrist,
      quality,
      notes;
  final int? simulatedCount;
  final bool confirmed;
  final double? createdAt, startUnix, endUnix, samplingHz;
  final String? fileName, fileError, storageError;
  final int sampleCount, sequenceGaps;
  bool get hasFile => fileName != null;
  bool get hasUsableFile => hasFile && fileError == null && sampleCount > 0;
  bool get validSetup =>
      participantId.trim().isNotEmpty &&
      researchHands.containsKey(dominantHand) &&
      researchHands.containsKey(wearingWrist) &&
      researchActivities.containsKey(activity) &&
      researchPostures.containsKey(posture) &&
      (activity != 'other' || activityDescription.trim().isNotEmpty);
  bool get canExport =>
      hasUsableFile &&
      validSetup &&
      confirmed &&
      quality != 'pending' &&
      storageError == null;
  String get activityName => researchActivities[activity] ?? '待標注';
  String get stateLabel => fileError != null
      ? '檔案需檢查'
      : !hasFile
      ? '等待檔案'
      : !confirmed
      ? '待標注'
      : '完整檔案已收到';
  double? get duration =>
      startUnix == null || endUnix == null ? null : endUnix! - startUnix!;
  DateTime? get startedAt => startUnix == null
      ? null
      : DateTime.fromMicrosecondsSinceEpoch(
          (startUnix! * 1e6).round(),
          isUtc: true,
        );
  Map<String, dynamic> toJson() => {
    'schema_version': 1,
    'session_id': id,
    'participant_id': participantId.trim(),
    'activity': activity,
    'activity_description': activityDescription.trim(),
    'posture': posture,
    'dominant_hand': dominantHand,
    'wearing_wrist': wearingWrist,
    'quality': quality,
    'notes': notes,
    'simulated_count': activity == 'simulated_straw' ? simulatedCount : null,
    'annotation_confirmed': confirmed,
    'created_unix_s': createdAt,
  };
  factory ResearchSession.fromJson(Map<String, dynamic> j) => ResearchSession(
    id: j['session_id'] as String,
    participantId: j['participant_id'] as String? ?? '',
    activity: j['activity'] as String? ?? '',
    activityDescription: j['activity_description'] as String? ?? '',
    posture: j['posture'] as String? ?? '',
    dominantHand: j['dominant_hand'] as String? ?? '',
    wearingWrist: j['wearing_wrist'] as String? ?? '',
    quality: j['quality'] as String? ?? 'pending',
    notes: j['notes'] as String? ?? '',
    simulatedCount: (j['simulated_count'] as num?)?.toInt(),
    confirmed: j['annotation_confirmed'] == true,
    createdAt: (j['created_unix_s'] as num?)?.toDouble(),
    fileName: j['file_name'] as String?,
    startUnix: (j['start_unix_s'] as num?)?.toDouble(),
    endUnix: (j['end_unix_s'] as num?)?.toDouble(),
    sampleCount: (j['sample_count'] as num?)?.toInt() ?? 0,
    samplingHz: (j['sampling_hz'] as num?)?.toDouble(),
    sequenceGaps: (j['sequence_gaps'] as num?)?.toInt() ?? 0,
    fileError: j['file_error'] as String?,
    storageError: j['storage_error'] as String?,
  );
  ResearchSession annotated({
    required ResearchProfile profile,
    required String activity,
    required String description,
    required String posture,
    required String quality,
    required String notes,
    int? simulatedCount,
    required bool confirmed,
  }) => ResearchSession(
    id: id,
    participantId: profile.participantId,
    dominantHand: profile.dominantHand,
    wearingWrist: profile.wearingWrist,
    activity: activity,
    activityDescription: description,
    posture: posture,
    quality: quality,
    notes: notes,
    simulatedCount: simulatedCount,
    confirmed: confirmed,
    createdAt: createdAt,
    fileName: fileName,
    startUnix: startUnix,
    endUnix: endUnix,
    sampleCount: sampleCount,
    samplingHz: samplingHz,
    sequenceGaps: sequenceGaps,
    fileError: fileError,
  );
  String get sessionCsv => researchCsv([
    [
      'schema_version',
      'session_id',
      'participant_id',
      'dominant_hand',
      'wearing_wrist',
      'start_unix_s',
      'end_unix_s',
      'sample_count',
      'sampling_hz',
      'sequence_gaps',
      'sensor_source',
      'acceleration_unit',
      'angular_velocity_unit',
    ],
    [
      1,
      id,
      participantId,
      dominantHand,
      wearingWrist,
      startUnix,
      endUnix,
      sampleCount,
      samplingHz,
      sequenceGaps,
      'CMDeviceMotion',
      'm/s^2',
      'deg/s',
    ],
  ]);
  String get annotationCsv => researchCsv([
    [
      'schema_version',
      'session_id',
      'participant_id',
      'start_unix_s',
      'end_unix_s',
      'activity',
      'activity_description',
      'posture',
      'annotation_source',
      'quality',
      'notes',
      'simulated_count',
      'annotation_confirmed',
    ],
    [
      1,
      id,
      participantId,
      startUnix,
      endUnix,
      activity,
      activityDescription,
      posture,
      'manual_whole_recording',
      quality,
      notes,
      activity == 'simulated_straw' ? simulatedCount : null,
      confirmed,
    ],
  ]);
}

// UTF-8 CSV, RFC 4180 quoting. Null counts remain empty, rather than becoming zero.
String researchCsv(List<List<Object?>> rows) =>
    '${rows.map((row) => row.map((v) {
      final s = v?.toString() ?? '';
      return RegExp('[,"\\r\\n]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
    }).join(',')).join('\r\n')}\r\n';

class WatchStartResult {
  const WatchStartResult(this.sessionId, {this.alreadyRecording = false});
  final String sessionId;
  final bool alreadyRecording;
}
