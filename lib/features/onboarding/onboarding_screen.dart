import 'package:flutter/material.dart';
import '../../core/models/child_profile.dart';
import '../../core/services/curriculum_service.dart';
import '../../core/widgets/animated_owl_mascot.dart';
import '../../core/widgets/tactile_3d_button.dart';

/// Màn hình Thiết lập Lần Đầu khi mới cài app để phụ huynh nhập sẵn thông tin bé,
/// tên bố mẹ giám sát và mã PIN giúp lọc thư viện câu hỏi chuẩn xác ngay từ đầu.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.initialProfile,
    required this.onCompleted,
  });

  final ChildProfile initialProfile;
  final ValueChanged<ChildProfile> onCompleted;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _childNameCtrl = TextEditingController();
  final _parentNameCtrl = TextEditingController();
  final _locationCtrl = TextEditingController(text: 'TP.HCM');
  final _pinCtrl = TextEditingController(text: '1234');

  int _age = 6;
  int _grade = 1;
  TextbookSeries _textbook = TextbookSeries.ketNoiTriThuc;
  String? _pinError;

  @override
  void dispose() {
    _childNameCtrl.dispose();
    _parentNameCtrl.dispose();
    _locationCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  void _finish() {
    final pin = _pinCtrl.text.trim();
    if (pin.length < 4) {
      setState(() => _pinError = 'Vui lòng nhập mã PIN ít nhất 4 chữ số');
      return;
    }

    final childName =
        _childNameCtrl.text.trim().isEmpty ? 'Bé Minh' : _childNameCtrl.text.trim();
    final parentName = _parentNameCtrl.text.trim().isEmpty
        ? 'Phụ huynh'
        : _parentNameCtrl.text.trim();
    final location =
        _locationCtrl.text.trim().isEmpty ? 'Việt Nam' : _locationCtrl.text.trim();

    widget.onCompleted(
      widget.initialProfile.copyWith(
        name: childName,
        age: _age,
        grade: _grade,
        textbook: _textbook,
        currentWeek: CurriculumService.estimateCurrentSchoolWeek(),
        speechRate: _grade <= 0 ? 0.40 : widget.initialProfile.speechRate,
        parentName: parentName,
        location: location,
        parentPin: pin,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFF3E0), Color(0xFFE6F6FF)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
              const Center(
                child: AnimatedOwlMascot(
                  mood: OwlMood.happy,
                  size: 118,
                  accessory: 'grad_cap',
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Chào mừng đến với LockWill!',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF1E293B),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Phụ huynh hãy điền nhanh thông tin để ứng dụng chọn đúng thư viện kiến thức theo lớp của bé nhé.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 18),
              Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: [
                      TextField(
                        controller: _childNameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Tên của bé (VD: Bé Minh)',
                          prefixIcon: Icon(Icons.child_care_rounded),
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
                                labelText: 'Tuổi của bé',
                                border: OutlineInputBorder(),
                              ),
                              items: ChildProfile.supportedAges
                                  .map((a) => DropdownMenuItem(
                                        value: a,
                                        child: Text('$a tuổi'),
                                      ))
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
                                labelText: 'Chương trình / Lớp',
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
                            '📚 Chương trình Giáo dục Mầm non (Bộ GD&ĐT) — Học qua hình ảnh, âm thanh & trò chơi đếm số, màu sắc, hình học, chữ cái, tiếng Anh & kỹ năng sống.',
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
                            prefixIcon: Icon(Icons.menu_book_rounded),
                            border: OutlineInputBorder(),
                          ),
                          items: TextbookSeries.values
                              .map((t) => DropdownMenuItem(
                                    value: t,
                                    child: Text(t.displayName),
                                  ))
                              .toList(),
                          onChanged: (v) => setState(
                              () => _textbook = v ?? TextbookSeries.ketNoiTriThuc),
                        ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _parentNameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Tên Bố/Mẹ giám sát',
                          prefixIcon: Icon(Icons.supervisor_account_rounded),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _locationCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Vị trí / Khu vực (VD: Quận 7, TP.HCM)',
                          prefixIcon: Icon(Icons.location_on_rounded),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _pinCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        decoration: InputDecoration(
                          labelText: 'Mật khẩu PIN Phụ huynh (4–6 số)',
                          prefixIcon: const Icon(Icons.lock_rounded),
                          errorText: _pinError,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Tactile3DButton(
                color: const Color(0xFFFF8C42),
                shadowColor: const Color(0xFFD16014),
                padding: const EdgeInsets.symmetric(vertical: 16),
                onPressed: _finish,
                child: const Text(
                  'Hoàn tất & Bắt đầu sử dụng 🚀',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
