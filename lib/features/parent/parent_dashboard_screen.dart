import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../../core/models/child_profile.dart';
import '../../core/models/daily_usage_state.dart';
import '../../core/platform/device_lock_service.dart';
import '../../core/services/audio_guide_service.dart';

class ParentDashboardScreen extends StatefulWidget {
  const ParentDashboardScreen({
    super.key,
    required this.profile,
    required this.usageState,
    required this.remainingSeconds,
    required this.audioGuide,
    required this.deviceLockService,
    required this.onSaveProfile,
    required this.onApplyDailyBaseNow,
    required this.onSimulateTimeUp,
    required this.onRequestPermissions,
    required this.onSyncQuestionsNow,
    required this.onSyncDeviceUsageNow,
  });

  final ChildProfile profile;
  final DailyUsageState usageState;
  final int remainingSeconds;
  final AudioGuideService audioGuide;
  final DeviceLockService deviceLockService;
  final ValueChanged<ChildProfile> onSaveProfile;
  final Future<void> Function(int minutes) onApplyDailyBaseNow;
  final VoidCallback onSimulateTimeUp;
  final VoidCallback onRequestPermissions;
  final Future<int> Function(String repo) onSyncQuestionsNow;
  final Future<String> Function(String repo, String token) onSyncDeviceUsageNow;

  @override
  State<ParentDashboardScreen> createState() => _ParentDashboardScreenState();
}

class _ParentDashboardScreenState extends State<ParentDashboardScreen> {
  late final TextEditingController _nameController;
  late final TextEditingController _parentNameController;
  late final TextEditingController _pinController;
  late final TextEditingController _locationController;
  late final TextEditingController _githubRepoController;
  late final TextEditingController _githubTokenController;
  late int _age;
  late int _grade;
  late TextbookSeries _textbook;
  late int _week;
  late int _baseMinutes;
  late int _maxMinutes;
  late int _extensionMinutes;
  late int _baseQuestions;
  late String _subjectMode;

  // Tùy chỉnh giọng đọc & âm thanh tiếng Việt
  late double _speechRate;
  late double _speechPitch;
  late String _voiceName;
  late SfxStyle _sfxStyle;
  List<VoiceOption> _availableVoices = const [];

  // Danh sách ứng dụng bị khóa trên máy
  late bool _lockAppStore;
  late Set<String> _blockedPackages;
  List<InstalledAppInfo> _installedApps = const [];
  bool _hasPermissions = false;
  bool _isAdminActive = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.profile.name);
    _parentNameController =
        TextEditingController(text: widget.profile.parentName);
    _pinController = TextEditingController(text: widget.profile.parentPin);
    _locationController = TextEditingController(text: widget.profile.location);
    _githubRepoController =
        TextEditingController(text: widget.profile.githubRepo);
    _githubTokenController =
        TextEditingController(text: widget.profile.githubToken);
    _age = widget.profile.age;
    _grade = widget.profile.grade;
    _textbook = widget.profile.textbook;
    _week = widget.profile.currentWeek;
    _baseMinutes = widget.profile.dailyBaseMinutes;
    _maxMinutes = widget.profile.dailyMaxMinutes;
    _extensionMinutes = widget.profile.extensionMinutes;
    _baseQuestions = widget.profile.baseQuestions;
    _subjectMode = widget.profile.subjectMode;
    _speechRate = widget.profile.speechRate;
    _speechPitch = widget.profile.speechPitch;
    _voiceName = widget.profile.voiceName;
    _sfxStyle = widget.profile.sfxStyle;
    _lockAppStore = widget.profile.lockAppStore;
    _blockedPackages = widget.profile.blockedPackages.toSet();
    if (_lockAppStore) {
      _blockedPackages.removeWhere(
        (p) => ChildProfile.appStorePackages.contains(p),
      );
    }
    _loadVoices();
    _loadDeviceAppsAndPermissions();
  }

  Future<void> _checkAndSelfUpdateApp() async {
    final repo = _githubRepoController.text.trim().isEmpty
        ? 'newsboy01/LockWill'
        : _githubRepoController.text.trim();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đang kiểm tra phiên bản mới từ GitHub...')),
    );
    try {
      final res = await http
          .get(
            Uri.parse(
              'https://github.com/$repo/releases/download/latest-apk/version.json',
            ),
            headers: const {'User-Agent': 'LockWill-App'},
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Chưa thấy bản phát hành mới (HTTP ${res.statusCode}).')),
        );
        return;
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final remoteCode = (data['versionCode'] as num?)?.toInt() ?? 0;
      final apkUrl = (data['apkUrl'] as String?) ?? '';
      final localCode = await widget.deviceLockService.getAppVersionCode();

      if (remoteCode <= localCode) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('App đang ở bản mới nhất (#$localCode)!')),
        );
        return;
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Tìm thấy bản mới (#$remoteCode)! Đang tải trực tiếp vào máy...'),
        ),
      );
      final msg = await widget.deviceLockService.downloadAndInstallApk(apkUrl);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Lỗi kiểm tra cập nhật: $e')),
      );
    }
  }

  Future<void> _loadDeviceAppsAndPermissions() async {
    final perm = await widget.deviceLockService.hasRequiredPermissions();
    final admin = await widget.deviceLockService.isDeviceAdminActive();
    final apps = await widget.deviceLockService.getInstalledApps(forceRefresh: true);
    if (!mounted) return;
    setState(() {
      _hasPermissions = perm;
      _isAdminActive = admin;
      _installedApps = apps;
      if (!kIsWeb && apps.length > 5) {
        final installedSet = apps.map((a) => a.packageName).toSet();
        _blockedPackages.removeWhere((pkg) => !installedSet.contains(pkg));
      }
      if (_lockAppStore) {
        _blockedPackages.removeWhere(
          (p) => ChildProfile.appStorePackages.contains(p),
        );
      }
    });
  }

  Future<void> _openAppPickerDialog() async {
    var query = '';
    var showOnlyLocked = false;
    final storeSet = ChildProfile.appStorePackages.toSet();

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final lowerQuery = query.toLowerCase();
            final filtered = _installedApps.where((a) {
              final matchSearch = a.appName.toLowerCase().contains(lowerQuery) ||
                  a.packageName.toLowerCase().contains(lowerQuery);
              if (!matchSearch) return false;
              if (showOnlyLocked) {
                return _blockedPackages.contains(a.packageName) ||
                    (_lockAppStore && storeSet.contains(a.packageName));
              }
              return true;
            }).toList();

            // Đưa các app đang khóa & kho ứng dụng lên đầu danh sách để dễ kiểm tra
            filtered.sort((a, b) {
              final aLocked = _blockedPackages.contains(a.packageName) ||
                  (_lockAppStore && storeSet.contains(a.packageName));
              final bLocked = _blockedPackages.contains(b.packageName) ||
                  (_lockAppStore && storeSet.contains(b.packageName));
              if (aLocked != bLocked) return aLocked ? -1 : 1;
              return a.appName.toLowerCase().compareTo(b.appName.toLowerCase());
            });

            return AlertDialog(
              title: Text('Chọn App bị khóa (${_blockedPackages.length})'),
              content: SizedBox(
                width: double.maxFinite,
                height: 410,
                child: Column(
                  children: [
                    TextField(
                      decoration: const InputDecoration(
                        hintText: 'Tìm YouTube, TikTok, Game...',
                        prefixIcon: Icon(Icons.search),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) => setModalState(() => query = v),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        ChoiceChip(
                          label: Text('Tất cả (${_installedApps.length})'),
                          selected: !showOnlyLocked,
                          onSelected: (_) =>
                              setModalState(() => showOnlyLocked = false),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('Đang khóa (${_blockedPackages.length})'),
                          selected: showOnlyLocked,
                          onSelected: (_) =>
                              setModalState(() => showOnlyLocked = true),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: filtered.isEmpty
                          ? const Center(
                              child: Text('Không tìm thấy ứng dụng phù hợp.'),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (_, idx) {
                                final app = filtered[idx];
                                final isStore =
                                    storeSet.contains(app.packageName);
                                final lockedByStoreToggle =
                                    _lockAppStore && isStore;
                                final checked = lockedByStoreToggle ||
                                    _blockedPackages.contains(app.packageName);
                                return CheckboxListTile(
                                  dense: true,
                                  value: checked,
                                  secondary: app.iconBytes != null
                                      ? ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          child: Image.memory(
                                            app.iconBytes!,
                                            width: 32,
                                            height: 32,
                                            fit: BoxFit.cover,
                                          ),
                                        )
                                      : const Icon(Icons.android_rounded),
                                  title: Text(
                                    app.appName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    lockedByStoreToggle
                                        ? '🛡️ Khóa 24/7 (Kho ứng dụng)'
                                        : app.packageName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: lockedByStoreToggle
                                          ? const Color(0xFF1D4ED8)
                                          : null,
                                      fontWeight: lockedByStoreToggle
                                          ? FontWeight.w700
                                          : null,
                                    ),
                                  ),
                                  onChanged: lockedByStoreToggle
                                      ? null
                                      : (v) {
                                          setModalState(() {
                                            if (v == true) {
                                              _blockedPackages
                                                  .add(app.packageName);
                                            } else {
                                              _blockedPackages
                                                  .remove(app.packageName);
                                            }
                                          });
                                          setState(() {});
                                        },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                if (_blockedPackages.isNotEmpty)
                  TextButton(
                    onPressed: () {
                      setModalState(() => _blockedPackages.clear());
                      setState(() {});
                    },
                    child: const Text('Bỏ chọn hết'),
                  ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Xong'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _loadVoices() async {
    final voices = await widget.audioGuide.getVietnameseVoices();
    if (!mounted) return;
    setState(() {
      _availableVoices = voices;
      if (_voiceName.isNotEmpty &&
          !voices.any((v) => v.name == _voiceName)) {
        _voiceName = '';
      }
    });
  }

  @override
  void dispose() {
    widget.audioGuide.restoreProfileVoice();
    _nameController.dispose();
    _parentNameController.dispose();
    _pinController.dispose();
    _locationController.dispose();
    _githubRepoController.dispose();
    _githubTokenController.dispose();
    super.dispose();
  }

  String _buildParentReportUrl() {
    final repoRaw = _githubRepoController.text.trim();
    final parts = repoRaw.split('/');
    if (parts.length == 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
      return 'https://${parts[0].toLowerCase()}.github.io/${parts[1]}/parent-report/';
    }
    return 'https://newsboy01.github.io/LockWill/parent-report/';
  }

  Future<void> _openParentReportWeb() async {
    final url = _buildParentReportUrl();
    final opened = await widget.deviceLockService.openExternalUrl(url);
    if (!opened && mounted) {
      await Clipboard.setData(ClipboardData(text: url));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Đã sao chép link trang đánh giá: $url')),
      );
    }
  }

  String _rateLabel(double rate) {
    if (rate <= 0.38) return 'Rất chậm rõ ràng (Phù hợp Mẫu giáo 4–5t & Lớp 1)';
    if (rate <= 0.48) return 'Chậm rõ ràng (Chuẩn Mẫu giáo lớn & Lớp 1–2)';
    if (rate <= 0.60) return 'Vừa phải (Chuẩn Lớp 3–4)';
    return 'Nhanh tự nhiên (Lớp 5)';
  }

  String _pitchLabel(double pitch) {
    if (pitch <= 0.92) return 'Trầm ấm';
    if (pitch <= 1.12) return 'Tự nhiên';
    return 'Tươi vui (Trẻ em yêu thích)';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Hồ sơ Bé & Cài đặt Phụ huynh'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Thống kê hôm nay: ${widget.profile.name} (${widget.profile.age} tuổi • ${ChildProfile.gradeShortLabel(widget.profile.grade)})',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Builder(
                    builder: (_) {
                      final remMins = (widget.remainingSeconds / 60)
                          .ceil()
                          .clamp(0, widget.usageState.grantedMinutes);
                      final usedMins = (widget.usageState.grantedMinutes - remMins)
                          .clamp(0, widget.usageState.grantedMinutes);
                      return Text(
                        'Còn lại: $remMins phút • Đã dùng: $usedMins/${widget.usageState.grantedMinutes} phút '
                        '• Gia hạn: ${widget.usageState.extensionCountToday} lần '
                        '• Đúng: ${widget.usageState.totalCorrectToday} câu',
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () {
                          widget.onRequestPermissions();
                          Future<void>.delayed(
                            const Duration(seconds: 2),
                            _loadDeviceAppsAndPermissions,
                          );
                        },
                        icon: Icon(
                          _hasPermissions
                              ? Icons.verified_user_rounded
                              : Icons.security_rounded,
                        ),
                        label: Text(
                          _hasPermissions
                              ? 'Đã cấp quyền khóa Android ✅'
                              : 'Cấp quyền khóa Android',
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: _openAppPickerDialog,
                        icon: const Icon(Icons.apps_rounded),
                        label: Text(
                          'Chọn App bị khóa (${_blockedPackages.length})',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          await widget.deviceLockService.requestDeviceAdmin();
                          Future<void>.delayed(
                            const Duration(seconds: 2),
                            _loadDeviceAppsAndPermissions,
                          );
                        },
                        icon: Icon(
                          _isAdminActive
                              ? Icons.shield_rounded
                              : Icons.admin_panel_settings_outlined,
                        ),
                        label: Text(
                          _isAdminActive
                              ? 'Chống gỡ app: ĐÃ BẬT ✅'
                              : 'Bật chống tự gỡ app',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => widget.deviceLockService
                            .requestIgnoreBatteryOptimization(),
                        icon: const Icon(Icons.battery_saver_rounded),
                        label: const Text('Tắt tối ưu pin (Chạy nền bền)'),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: widget.onSimulateTimeUp,
                        icon: const Icon(Icons.lock_clock_rounded),
                        label: const Text('Khóa ngay (Test hết giờ)'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    secondary: const Icon(
                      Icons.store_mall_directory_rounded,
                      color: Color(0xFF1D4ED8),
                    ),
                    title: const Text(
                      '🛡️ Khóa CH Play & Kho ứng dụng (24/7)',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: const Text(
                      'Ngăn trẻ tự tải game hoặc ứng dụng lạ ngay cả khi đang còn giờ giải trí.',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: _lockAppStore,
                    onChanged: (v) {
                      setState(() {
                        _lockAppStore = v;
                        if (v) {
                          _blockedPackages.removeWhere(
                            (p) => ChildProfile.appStorePackages.contains(p),
                          );
                        }
                      });
                    },
                  ),
                  if (_blockedPackages.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _blockedPackages.map((pkg) {
                        final matched = _installedApps
                            .where((a) => a.packageName == pkg)
                            .toList();
                        final name = matched.isNotEmpty
                            ? matched.first.appName
                            : pkg.split('.').last;
                        return InputChip(
                          visualDensity: VisualDensity.compact,
                          avatar: matched.isNotEmpty &&
                                  matched.first.iconBytes != null
                              ? Image.memory(matched.first.iconBytes!,
                                  width: 18, height: 18)
                              : const Icon(Icons.lock_rounded, size: 15),
                          label: Text(name, style: const TextStyle(fontSize: 12)),
                          onDeleted: () =>
                              setState(() => _blockedPackages.remove(pkg)),
                        );
                      }).toList(),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            color: const Color(0xFFEFF6FF),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '📊 Trang Web Đánh Giá Học Tập của Bé',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1E3A8A),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _buildParentReportUrl(),
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF2563EB),
                      decoration: TextDecoration.underline,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _openParentReportWeb,
                        icon: const Icon(Icons.open_in_browser_rounded),
                        label: const Text('Mở trang Web đánh giá'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final url = _buildParentReportUrl();
                          await Clipboard.setData(ClipboardData(text: url));
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Đã sao chép link: $url')),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded),
                        label: const Text('Sao chép link'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            '1. Thông tin hồ sơ của bé',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _nameController,
            decoration: const InputDecoration(
              labelText: 'Tên gọi của bé',
              prefixIcon: Icon(Icons.child_care_rounded),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _parentNameController,
            decoration: const InputDecoration(
              labelText: 'Tên Bố/Mẹ giám sát',
              prefixIcon: Icon(Icons.supervisor_account_rounded),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _locationController,
            decoration: const InputDecoration(
              labelText: 'Vị trí / Khu vực (VD: Quận 7, TP.HCM)',
              prefixIcon: Icon(Icons.location_on_rounded),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  value: _age.clamp(4, 11),
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Tuổi',
                    border: OutlineInputBorder(),
                  ),
                  items: ChildProfile.supportedAges
                      .map((a) =>
                          DropdownMenuItem(value: a, child: Text('$a tuổi')))
                      .toList(),
                  onChanged: (v) {
                    final newAge = v ?? 6;
                    setState(() {
                      _age = newAge;
                      if (newAge == 4) {
                        _grade = -1;
                      } else if (newAge == 5) {
                        _grade = 0;
                      } else if (_grade <= 0) {
                        _grade = (newAge - 5).clamp(1, 5);
                      }
                    });
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<int>(
                  value: _grade.clamp(-1, 5),
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Chương trình / Lớp học',
                    border: OutlineInputBorder(),
                  ),
                  items: ChildProfile.supportedGrades
                      .map((g) => DropdownMenuItem(
                            value: g,
                            child: Text(
                              ChildProfile.gradeLabel(g),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ))
                      .toList(),
                  onChanged: (v) {
                    final newGrade = v ?? 1;
                    setState(() {
                      _grade = newGrade;
                      if (newGrade <= -1) {
                        _age = 4;
                      } else if (newGrade == 0) {
                        _age = 5;
                      } else if (_age < 6) {
                        _age = (newGrade + 5).clamp(6, 11);
                      }
                    });
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_grade <= 0)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF8E7),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFCD34D)),
              ),
              child: const Text(
                '📚 Chương trình Mầm non (Bộ GD&ĐT) — Đếm số, màu sắc, hình học, chữ cái, tiếng Anh & kỹ năng sống.',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF92400E),
                ),
              ),
            )
          else
            DropdownButtonFormField<TextbookSeries>(
              value: _textbook,
              decoration: const InputDecoration(
                labelText: 'Bộ sách nhà trường đang dạy',
                border: OutlineInputBorder(),
              ),
              items: TextbookSeries.values
                  .map(
                    (t) => DropdownMenuItem(
                      value: t,
                      child: Text(t.displayName),
                    ),
                  )
                  .toList(),
              onChanged: (v) =>
                  setState(() => _textbook = v ?? TextbookSeries.ketNoiTriThuc),
            ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: const [
              'random',
              'Toán',
              'Tiếng Việt',
              'Tiếng Anh',
              'Tự nhiên & Xã hội',
              'Đố vui',
            ].contains(_subjectMode)
                ? _subjectMode
                : 'random',
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Chế độ chủ đề câu hỏi',
              prefixIcon: Icon(Icons.category_rounded),
              border: OutlineInputBorder(),
            ),
            items: _grade <= 0
                ? const [
                    DropdownMenuItem(
                      value: 'random',
                      child: Text(
                        '🎲 Ngẫu nhiên nhiều chủ đề (Tất cả lĩnh vực Mầm non)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'Toán',
                      child: Text(
                        '🔢 Toán mầm non (Đếm hình, Hình học, So sánh)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'Tiếng Việt',
                      child: Text(
                        '📖 Ngôn ngữ & Chữ cái (Mẫu giáo)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'Tiếng Anh',
                      child: Text(
                        '🇬🇧 Tiếng Anh mầm non (Màu sắc, Con vật, Số đếm)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'Tự nhiên & Xã hội',
                      child: Text(
                        '🌿 Khám phá Thế giới & Kỹ năng sống',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'Đố vui',
                      child: Text(
                        '💡 Đố vui & Tư duy Mầm non',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ]
                : const [
                    DropdownMenuItem(
                      value: 'random',
                      child: Text('🎲 Ngẫu nhiên nhiều chủ đề (Tất cả các môn)'),
                    ),
                    DropdownMenuItem(
                      value: 'Toán',
                      child: Text('🔢 Chỉ chủ đề Toán'),
                    ),
                    DropdownMenuItem(
                      value: 'Tiếng Việt',
                      child: Text('📖 Chỉ chủ đề Tiếng Việt'),
                    ),
                    DropdownMenuItem(
                      value: 'Tiếng Anh',
                      child: Text('🇬🇧 Chỉ chủ đề Tiếng Anh'),
                    ),
                    DropdownMenuItem(
                      value: 'Tự nhiên & Xã hội',
                      child: Text('🌿 Chỉ Tự nhiên & Xã hội / Đạo đức'),
                    ),
                    DropdownMenuItem(
                      value: 'Đố vui',
                      child: Text('💡 Chỉ Đố vui & Tư duy'),
                    ),
                  ],
            onChanged: (v) => setState(() => _subjectMode = v ?? 'random'),
          ),
          if (_grade >= 1) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: Text('Tuần học hiện tại: Tuần $_week')),
                IconButton(
                  onPressed: () =>
                      setState(() => _week = (_week - 1).clamp(1, 35)),
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                IconButton(
                  onPressed: () =>
                      setState(() => _week = (_week + 1).clamp(1, 35)),
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
          ],
          const Divider(height: 30),
          const Text(
            '2. Tùy chỉnh Giọng đọc Tiếng Việt & Âm thanh',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _voiceName,
            decoration: const InputDecoration(
              labelText: 'Giọng đọc Tiếng Việt trên thiết bị',
              prefixIcon: Icon(Icons.record_voice_over_rounded),
              border: OutlineInputBorder(),
            ),
            items: [
              const DropdownMenuItem(
                value: '',
                child: Text('Mặc định chuẩn Tiếng Việt (vi-VN)'),
              ),
              ..._availableVoices.map(
                (v) => DropdownMenuItem(
                  value: v.name,
                  child: Text(v.label, overflow: TextOverflow.ellipsis),
                ),
              ),
            ],
            onChanged: (v) => setState(() => _voiceName = v ?? ''),
          ),
          const SizedBox(height: 12),
          Text('Tốc độ đọc: ${_rateLabel(_speechRate)}'),
          Slider(
            value: _speechRate.clamp(0.25, 0.75),
            min: 0.25,
            max: 0.75,
            divisions: 10,
            label: _speechRate.toStringAsFixed(2),
            onChanged: (v) => setState(() => _speechRate = v),
          ),
          Text('Ngữ điệu / Cao độ: ${_pitchLabel(_speechPitch)}'),
          Slider(
            value: _speechPitch.clamp(0.8, 1.3),
            min: 0.8,
            max: 1.3,
            divisions: 10,
            label: _speechPitch.toStringAsFixed(2),
            onChanged: (v) => setState(() => _speechPitch = v),
          ),
          DropdownButtonFormField<SfxStyle>(
            value: _sfxStyle,
            decoration: const InputDecoration(
              labelText: 'Kiểu âm thanh hiệu ứng (Đúng / Sai)',
              prefixIcon: Icon(Icons.music_note_rounded),
              border: OutlineInputBorder(),
            ),
            items: SfxStyle.values
                .map(
                  (s) => DropdownMenuItem(
                    value: s,
                    child: Text(s.displayName),
                  ),
                )
                .toList(),
            onChanged: (v) => setState(() => _sfxStyle = v ?? SfxStyle.cheerful),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () {
              final name = _nameController.text.trim().isEmpty
                  ? 'bé'
                  : _nameController.text.trim();
              widget.audioGuide.testVoice(
                rate: _speechRate,
                pitch: _speechPitch,
                voiceName: _voiceName,
                sampleText:
                    'Chào $name! Bạn Cú mèo đang đọc thử giọng tiếng Việt cho ${ChildProfile.gradeLabel(_grade)} nè!',
              );
            },
            icon: const Icon(Icons.play_circle_fill_rounded),
            label: const Text('Nghe thử giọng đọc hiện tại'),
          ),
          const Divider(height: 30),
          const Text(
            '3. Thời gian sử dụng, Bậc thang Gia hạn & Bảo mật',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text('Quỹ thời gian mặc định đầu ngày: $_baseMinutes phút'),
          Slider(
            value: _baseMinutes.toDouble().clamp(10, 90),
            min: 10,
            max: 90,
            divisions: 16,
            label: '$_baseMinutes phút',
            onChanged: (v) => setState(() => _baseMinutes = v.round()),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () async {
                await widget.onApplyDailyBaseNow(_baseMinutes);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Đã đặt lại quỹ giờ hôm nay thành $_baseMinutes phút!',
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: Text('Áp dụng quỹ $_baseMinutes phút cho hôm nay ngay'),
            ),
          ),
          const SizedBox(height: 8),
          Text('Giới hạn trần tối đa mỗi ngày: $_maxMinutes phút (${(_maxMinutes / 60).toStringAsFixed(1)} giờ)'),
          Slider(
            value: _maxMinutes.toDouble().clamp(60, 480),
            min: 60,
            max: 480,
            divisions: 14,
            label: '$_maxMinutes phút',
            onChanged: (v) => setState(() => _maxMinutes = v.round()),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<int>(
            value: [5, 10, 15, 20, 30].contains(_extensionMinutes)
                ? _extensionMinutes
                : 15,
            decoration: const InputDecoration(
              labelText: 'Thời lượng mỗi lần gia hạn thêm',
              prefixIcon: Icon(Icons.more_time_rounded),
              border: OutlineInputBorder(),
            ),
            items: [5, 10, 15, 20, 30]
                .map((m) => DropdownMenuItem(
                      value: m,
                      child: Text('+$m phút mỗi lần làm bài'),
                    ))
                .toList(),
            onChanged: (v) => setState(() => _extensionMinutes = v ?? 15),
          ),
          const SizedBox(height: 10),
          Text(
            'Số câu hỏi chuẩn (mốc 15 phút): $_baseQuestions câu → Lượt 1 (+$_extensionMinutes phút) cần ${((_baseQuestions * _extensionMinutes) / 15.0).round().clamp(3, 25)} câu, các lượt sau +2 câu & tăng dần độ khó trong ${ChildProfile.gradeLabel(_grade)}.',
            style: const TextStyle(fontSize: 13),
          ),
          Slider(
            value: _baseQuestions.toDouble().clamp(3, 15),
            min: 3,
            max: 15,
            divisions: 12,
            label: '$_baseQuestions câu',
            onChanged: (v) => setState(() => _baseQuestions = v.round()),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _pinController,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: const InputDecoration(
              labelText: 'Mã PIN Phụ huynh',
              prefixIcon: Icon(Icons.lock_rounded),
              border: OutlineInputBorder(),
            ),
          ),
          const Divider(height: 30),
          const Text(
            '4. Tự động cập nhật & Đồng bộ Báo cáo GitHub',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _githubRepoController,
            decoration: const InputDecoration(
              labelText: 'Kho GitHub (VD: newsboy01/LockWill)',
              prefixIcon: Icon(Icons.cloud_sync_rounded),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _githubTokenController,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'GitHub Token (để tự đẩy báo cáo học tập của bé)',
              prefixIcon: Icon(Icons.vpn_key_rounded),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  final count = await widget.onSyncQuestionsNow(
                    _githubRepoController.text.trim(),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        count > 0
                            ? 'Đã tải $count câu hỏi mới nhất từ GitHub!'
                            : 'Không kết nối được GitHub, đang dùng dữ liệu offline.',
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.download_for_offline_rounded),
                label: const Text('Cập nhật bộ câu hỏi từ GitHub'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final status = await widget.onSyncDeviceUsageNow(
                    _githubRepoController.text.trim(),
                    _githubTokenController.text.trim(),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(status)),
                  );
                },
                icon: const Icon(Icons.cloud_upload_rounded),
                label: const Text('Đẩy lịch sử dùng máy lên Web ngay'),
              ),
              FilledButton.tonalIcon(
                onPressed: _checkAndSelfUpdateApp,
                icon: const Icon(Icons.system_update_rounded),
                label: const Text('Tự kiểm tra & Cập nhật App (1 chạm)'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () {
              final cleanName = _nameController.text.trim();
              final cleanParent = _parentNameController.text.trim();
              final cleanPin = _pinController.text.trim();
              final cleanLocation = _locationController.text.trim();
              final cleanRepo = _githubRepoController.text.trim();
              widget.onSaveProfile(
                widget.profile.copyWith(
                  name: cleanName.isEmpty ? 'Bé' : cleanName,
                  parentName: cleanParent.isEmpty ? 'Phụ huynh' : cleanParent,
                  age: _age,
                  grade: _grade,
                  textbook: _textbook,
                  currentWeek: _week,
                  dailyBaseMinutes: _baseMinutes,
                  dailyMaxMinutes: _maxMinutes,
                  extensionMinutes: _extensionMinutes,
                  baseQuestions: _baseQuestions,
                  subjectMode: _subjectMode,
                  parentPin: cleanPin.isEmpty ? '1234' : cleanPin,
                  speechRate: _speechRate,
                  speechPitch: _speechPitch,
                  voiceName: _voiceName,
                  sfxStyle: _sfxStyle,
                  location: cleanLocation.isEmpty ? 'Việt Nam' : cleanLocation,
                  githubRepo:
                      cleanRepo.isEmpty ? 'newsboy01/LockWill' : cleanRepo,
                  githubToken: _githubTokenController.text.trim(),
                  lockAppStore: _lockAppStore,
                  blockedPackages: _blockedPackages.toList(),
                ),
              );
              Navigator.of(context).pop();
            },
            icon: const Icon(Icons.save_rounded),
            label: const Text('Lưu hồ sơ & cấu hình'),
          ),
        ],
          ),
        ),
      ),
    );
  }
}
