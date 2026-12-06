enum TextbookSeries {
  ketNoiTriThuc('ket_noi_tri_thuc', 'Kết nối tri thức với cuộc sống'),
  chanTroiSangTao('chan_troi_sang_tao', 'Chân trời sáng tạo'),
  canhDieu('canh_dieu', 'Cánh Diều');

  const TextbookSeries(this.code, this.displayName);
  final String code;
  final String displayName;

  static TextbookSeries fromCode(String code) {
    return TextbookSeries.values.firstWhere(
      (e) => e.code == code,
      orElse: () => TextbookSeries.ketNoiTriThuc,
    );
  }
}

enum SfxStyle {
  cheerful('cheerful', 'Vui tươi (Chuông sáng)'),
  gentle('gentle', 'Nhẹ nhàng (Êm dịu)'),
  off('off', 'Chỉ đọc giọng nói (Tắt nhạc hiệu ứng)');

  const SfxStyle(this.code, this.displayName);
  final String code;
  final String displayName;

  static SfxStyle fromCode(String code) {
    return SfxStyle.values.firstWhere(
      (e) => e.code == code,
      orElse: () => SfxStyle.cheerful,
    );
  }
}

class ChildProfile {
  const ChildProfile({
    required this.name,
    required this.age,
    required this.grade,
    required this.textbook,
    required this.currentWeek,
    required this.dailyBaseMinutes,
    required this.dailyMaxMinutes,
    required this.parentPin,
    this.parentName = 'Phụ huynh',
    this.extensionMinutes = 15,
    this.baseQuestions = 5,
    this.subjectMode = 'random',
    this.speechRate = 0.45,
    this.speechPitch = 1.08,
    this.voiceName = '',
    this.sfxStyle = SfxStyle.cheerful,
    this.location = 'Việt Nam',
    this.githubRepo = 'newsboy01/LockWill',
    this.githubToken = '',
    this.stars = 0,
    this.owlAccessory = 'grad_cap',
    this.bgmEnabled = false,
    this.lockAppStore = true,
    this.blockedPackages = const [
      'com.google.android.youtube',
      'com.zhiliaoapp.musically',
    ],
  });

  /// Danh sách gói Kho ứng dụng (CH Play, OPPO App Market, Galaxy Store, Xiaomi GetApps...)
  /// để khóa 24/7 khi bật `lockAppStore`, ngăn trẻ tự tải game hoặc app lạ.
  static const List<String> appStorePackages = [
    'com.android.vending',
    'com.heytap.market',
    'com.oppo.market',
    'com.sec.android.app.samsungapps',
    'com.xiaomi.mipicks',
    'com.bbk.appstore',
    'com.huawei.appmarket',
    'com.amazon.venezia',
    'com.apkpure.aegon',
    'com.aptoide.partners',
  ];

  final String name;
  final int age; // 4..11
  final int grade; // -1: Mẫu giáo nhỏ (4t), 0: Mẫu giáo lớn (5t), 1..5: Lớp 1..5
  final TextbookSeries textbook;
  final int currentWeek; // 1..35
  final int dailyBaseMinutes;
  final int dailyMaxMinutes; // Mở rộng lên tới 480 phút/ngày
  final String parentPin;
  final String parentName;

  /// Tùy chỉnh thời lượng mỗi lần gia hạn và số câu hỏi cơ bản tương ứng.
  final int extensionMinutes; // 5, 10, 15, 20, 30
  final int baseQuestions; // 3..15

  /// Chế độ chủ đề câu hỏi:
  /// `random` (Ngẫu nhiên nhiều chủ đề) hoặc tên 1 môn cụ thể (`Toán`, `Tiếng Việt`, `Tiếng Anh`, `Tự nhiên & Xã hội`, `Đố vui`).
  final String subjectMode;

  /// Tùy chỉnh giọng đọc tiếng Việt cho trẻ từ Mầm non (4-5 tuổi) đến Lớp 1-5.
  final double speechRate; // 0.25 .. 0.75
  final double speechPitch; // 0.8 .. 1.3
  final String voiceName;
  final SfxStyle sfxStyle;

  final String location;
  final String githubRepo;
  final String githubToken;

  /// Gamification
  final int stars;
  final String owlAccessory; // none | grad_cap | glasses | crown
  final bool bgmEnabled;
  final bool lockAppStore;

  final List<String> blockedPackages;

  List<String> get effectiveAlwaysBlockedPackages =>
      lockAppStore ? appStorePackages : const [];

  static const List<int> supportedAges = [4, 5, 6, 7, 8, 9, 10, 11];
  static const List<int> supportedGrades = [-1, 0, 1, 2, 3, 4, 5];

  bool get isPreschool => grade <= 0;
  bool get isAudioFirstGrade => grade <= 2;

  static String gradeLabel(int grade) {
    if (grade <= -1) return 'Mẫu giáo nhỏ (4 tuổi)';
    if (grade == 0) return 'Mẫu giáo lớn (5 tuổi)';
    return 'Lớp $grade';
  }

  static String gradeShortLabel(int grade) {
    if (grade <= -1) return 'MG nhỏ (4t)';
    if (grade == 0) return 'MG lớn (5t)';
    return 'Lớp $grade';
  }

  String get gradeDisplayName => gradeLabel(grade);

  ChildProfile copyWith({
    String? name,
    int? age,
    int? grade,
    TextbookSeries? textbook,
    int? currentWeek,
    int? dailyBaseMinutes,
    int? dailyMaxMinutes,
    String? parentPin,
    String? parentName,
    int? extensionMinutes,
    int? baseQuestions,
    String? subjectMode,
    double? speechRate,
    double? speechPitch,
    String? voiceName,
    SfxStyle? sfxStyle,
    String? location,
    String? githubRepo,
    String? githubToken,
    int? stars,
    String? owlAccessory,
    bool? bgmEnabled,
    bool? lockAppStore,
    List<String>? blockedPackages,
  }) {
    return ChildProfile(
      name: name ?? this.name,
      age: age ?? this.age,
      grade: grade ?? this.grade,
      textbook: textbook ?? this.textbook,
      currentWeek: currentWeek ?? this.currentWeek,
      dailyBaseMinutes: dailyBaseMinutes ?? this.dailyBaseMinutes,
      dailyMaxMinutes: dailyMaxMinutes ?? this.dailyMaxMinutes,
      parentPin: parentPin ?? this.parentPin,
      parentName: parentName ?? this.parentName,
      extensionMinutes: extensionMinutes ?? this.extensionMinutes,
      baseQuestions: baseQuestions ?? this.baseQuestions,
      subjectMode: subjectMode ?? this.subjectMode,
      speechRate: speechRate ?? this.speechRate,
      speechPitch: speechPitch ?? this.speechPitch,
      voiceName: voiceName ?? this.voiceName,
      sfxStyle: sfxStyle ?? this.sfxStyle,
      location: location ?? this.location,
      githubRepo: githubRepo ?? this.githubRepo,
      githubToken: githubToken ?? this.githubToken,
      stars: stars ?? this.stars,
      owlAccessory: owlAccessory ?? this.owlAccessory,
      bgmEnabled: bgmEnabled ?? this.bgmEnabled,
      lockAppStore: lockAppStore ?? this.lockAppStore,
      blockedPackages: blockedPackages ?? this.blockedPackages,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'age': age,
        'grade': grade,
        'textbook': textbook.code,
        'currentWeek': currentWeek,
        'dailyBaseMinutes': dailyBaseMinutes,
        'dailyMaxMinutes': dailyMaxMinutes,
        'parentPin': parentPin,
        'parentName': parentName,
        'extensionMinutes': extensionMinutes,
        'baseQuestions': baseQuestions,
        'subjectMode': subjectMode,
        'speechRate': speechRate,
        'speechPitch': speechPitch,
        'voiceName': voiceName,
        'sfxStyle': sfxStyle.code,
        'location': location,
        'githubRepo': githubRepo,
        'githubToken': githubToken,
        'stars': stars,
        'owlAccessory': owlAccessory,
        'bgmEnabled': bgmEnabled,
        'lockAppStore': lockAppStore,
        'blockedPackages': blockedPackages,
      };

  factory ChildProfile.fromJson(Map<String, dynamic> json) {
    return ChildProfile(
      name: (json['name'] as String?) ?? 'Bé Minh',
      age: (json['age'] as int?) ?? 6,
      grade: (json['grade'] as int?) ?? 1,
      textbook: TextbookSeries.fromCode((json['textbook'] as String?) ?? ''),
      currentWeek: (json['currentWeek'] as int?) ?? 12,
      dailyBaseMinutes: (json['dailyBaseMinutes'] as int?) ?? 30,
      dailyMaxMinutes: (json['dailyMaxMinutes'] as int?) ?? 240,
      parentPin: (json['parentPin'] as String?) ?? '1234',
      parentName: (json['parentName'] as String?) ?? 'Phụ huynh',
      extensionMinutes: (json['extensionMinutes'] as int?) ?? 15,
      baseQuestions: (json['baseQuestions'] as int?) ?? 5,
      subjectMode: (json['subjectMode'] as String?) ?? 'random',
      speechRate: ((json['speechRate'] as num?) ?? 0.45).toDouble(),
      speechPitch: ((json['speechPitch'] as num?) ?? 1.08).toDouble(),
      voiceName: (json['voiceName'] as String?) ?? '',
      sfxStyle: SfxStyle.fromCode((json['sfxStyle'] as String?) ?? 'cheerful'),
      location: (json['location'] as String?) ?? 'Việt Nam',
      githubRepo: (json['githubRepo'] as String?) ?? 'newsboy01/LockWill',
      githubToken: (json['githubToken'] as String?) ?? '',
      stars: (json['stars'] as int?) ?? 0,
      owlAccessory: (json['owlAccessory'] as String?) ?? 'grad_cap',
      bgmEnabled: (json['bgmEnabled'] as bool?) ?? false,
      lockAppStore: (json['lockAppStore'] as bool?) ?? true,
      blockedPackages: List<String>.from(
        (json['blockedPackages'] as List<dynamic>?) ??
            const ['com.google.android.youtube', 'com.zhiliaoapp.musically'],
      ),
    );
  }
}
