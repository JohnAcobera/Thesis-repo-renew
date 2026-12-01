import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thesis_repo_renew/models/classroom_model.dart';
import 'package:thesis_repo_renew/models/instructor_todo_task.dart';
import 'package:thesis_repo_renew/models/user_model.dart';
import 'package:thesis_repo_renew/services/classroom_service.dart';
import 'package:thesis_repo_renew/services/instructor_todo_service.dart';
import 'package:thesis_repo_renew/models/instructor_report.dart';
import 'package:thesis_repo_renew/services/instructor_reports_service.dart';
import 'package:thesis_repo_renew/screens/home/instructor_home_screen.dart';
import 'package:thesis_repo_renew/screens/profile_screen.dart';
import 'package:thesis_repo_renew/widgets/instructor_side_menu.dart';

void main() {
  testWidgets('summary panel remains visible across instructor sections', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final classroomRepository = _PendingDashboardStatsClassroomRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: InstructorHomeScreen(
          classroomService: classroomRepository,
          reportsRepository: _FakeInstructorReportsRepository(),
          todoRepository: _FakeInstructorTodoRepository(),
          user: const UserModel(
            id: 1,
            fullName: 'Instructor Name',
            email: 'instructor@example.com',
            role: 'instructor',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final summaryPanel = find.byKey(
      const ValueKey('instructor-summary-metrics-card'),
    );
    expect(find.text('—'), findsNWidgets(2));

    classroomRepository.statsCompleter.complete(
      await _FakeClassroomRepository().getInstructorDashboardStats(),
    );
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);

    for (final section in ['My Classroom', 'Reports', 'Dashboard']) {
      await tester.tap(find.byTooltip('Open menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(section).first);
      await tester.pumpAndSettle();

      expect(summaryPanel, findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
    }
  });

  testWidgets('summary panel scrolls with dashboard content', (tester) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: InstructorHomeScreen(
          classroomService: _FakeClassroomRepository(),
          reportsRepository: _FakeInstructorReportsRepository(),
          todoRepository: _FakeInstructorTodoRepository(),
          user: const UserModel(
            id: 1,
            fullName: 'Instructor Name',
            email: 'instructor@example.com',
            role: 'instructor',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final summaryPanel = find.byKey(
      const ValueKey('instructor-summary-metrics-card'),
    );
    final dashboardHeading = find.text('Your teaching overview');
    final summaryRect = tester.getRect(summaryPanel);
    final headingY = tester.getTopLeft(dashboardHeading).dy;
    await tester.drag(dashboardHeading, const Offset(0, -200));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(summaryPanel).dy, lessThan(summaryRect.top));
    expect(tester.getTopLeft(dashboardHeading).dy, lessThan(headingY));
  });

  testWidgets('instructor overview shows classroom and student totals', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: InstructorHomeScreen(
          classroomService: _FakeClassroomRepository(),
          reportsRepository: _FakeInstructorReportsRepository(),
          todoRepository: _FakeInstructorTodoRepository(),
          user: const UserModel(
            id: 1,
            fullName: 'Instructor Name',
            email: 'instructor@example.com',
            role: 'instructor',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Classrooms'), findsOneWidget);
    expect(find.text('Total students'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('instructor-overview-header')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('instructor-overview-header')),
        matching: find.text('Your teaching overview'),
      ),
      findsOneWidget,
    );
    expect(find.text('Active classes'), findsNothing);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(
      tester
          .getRect(
            find.byKey(const ValueKey('instructor-summary-metrics-card')),
          )
          .left,
      tester
          .getRect(find.byKey(const ValueKey('instructor-overview-header')))
          .left,
    );
    expect(
      tester
          .getRect(
            find.byKey(const ValueKey('instructor-summary-metrics-card')),
          )
          .top,
      lessThan(
        tester
            .getRect(find.byKey(const ValueKey('instructor-overview-header')))
            .top,
      ),
    );
    expect(
      tester
          .getRect(
            find.byKey(const ValueKey('instructor-summary-metrics-card')),
          )
          .right,
      tester.getRect(find.byKey(const ValueKey('instructor-todo-panel'))).right,
    );
    final lowStatsRect = tester.getRect(
      find.byKey(const ValueKey('instructor-low-stats-panel')),
    );
    final todoRect = tester.getRect(
      find.byKey(const ValueKey('instructor-todo-panel')),
    );
    expect(lowStatsRect.top, todoRect.top);
    expect(lowStatsRect.bottom, todoRect.bottom);
  });

  testWidgets('instructor profile shows only instructor menu items', (
    tester,
  ) async {
    InstructorMenuItem? selectedItem;
    await tester.pumpWidget(
      MaterialApp(
        home: ProfileScreen(
          username: 'Instructor Name',
          email: 'instructor@example.com',
          role: 'instructor',
          onInstructorMenuSelected: (item) => selectedItem = item,
        ),
      ),
    );

    await tester.tap(find.byTooltip('Open menu'));
    await tester.pumpAndSettle();
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('My Classroom'), findsOneWidget);
    expect(find.text('Reports'), findsOneWidget);
    expect(find.text('Leaderboard'), findsNothing);
    expect(find.text('Inventory'), findsNothing);

    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();
    expect(selectedItem, InstructorMenuItem.reports);
  });

  testWidgets('instructor dashboard and reusable side menu render', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final size in [
      const Size(400, 800),
      const Size(1280, 900),
      const Size(1640, 900),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          home: InstructorHomeScreen(
            key: ValueKey(size),
            classroomService: _FakeClassroomRepository(),
            reportsRepository: _FakeInstructorReportsRepository(),
            todoRepository: _FakeInstructorTodoRepository(),
            user: UserModel(
              id: 1,
              fullName: 'Instructor Name',
              email: 'instructor@example.com',
              role: 'instructor',
              createdAt: DateTime(2023, 9, 5),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final heading in ['Total students', 'Classrooms', 'My tasks']) {
        expect(find.text(heading), findsOneWidget);
      }
      expect(find.text('Active classes'), findsNothing);
      expect(find.text('Create activity'), findsNothing);
      expect(find.text('Quizzes created'), findsNothing);
      expect(find.text('Generate a quiz'), findsNothing);
      expect(find.text('Class performance'), findsNothing);
      expect(find.text('Students with low stats'), findsOneWidget);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('instructor-todo-panel')))
            .height,
        size.width < 600 ? 480 : 420,
      );
      final riskPanelTitle = tester.getRect(
        find.text('Students with low stats'),
      );
      final todoPanel = tester.getRect(
        find.byKey(const ValueKey('instructor-todo-panel')),
      );
      if (size.width < 600) {
        expect(riskPanelTitle.top, lessThan(todoPanel.top));
      } else {
        expect(riskPanelTitle.left, lessThan(todoPanel.left));
      }
      for (final mockValue in ['128', '78%', 'Student A', 'Student B']) {
        expect(find.text(mockValue), findsNothing);
      }
      expect(find.text('Report Student'), findsOneWidget);
      expect(find.text('Improvement -18 pts'), findsOneWidget);
      expect(find.text('Support Needed Student'), findsOneWidget);

      expect(find.text('3'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('Average score'), findsNothing);
      expect(find.text('—'), findsNothing);
      if (size.width >= 600) {
        final metricLabelTops = [
          'Total students',
          'Classrooms',
        ].map((label) => tester.getTopLeft(find.text(label)).dy);
        expect(metricLabelTops.toSet(), hasLength(1));
      }
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Open menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dashboard'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Open menu'));
      await tester.pumpAndSettle();

      for (final menuItem in [
        'Dashboard',
        'My Classroom',
        'Reports',
        'Logout',
      ]) {
        expect(find.text(menuItem), findsOneWidget);
      }
      expect(find.text('Learning Materials'), findsNothing);
      expect(find.text('About'), findsNothing);
      expect(find.text('Settings'), findsNothing);
      expect(find.text('INSTRUCTOR'), findsOneWidget);
      final profileDetailsCount = size.width >= 600 ? 2 : 1;
      expect(find.text('Instructor Name'), findsNWidgets(profileDetailsCount));
      expect(
        find.text('instructor@example.com'),
        findsNWidgets(profileDetailsCount),
      );
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();
      expect(find.text('Student performance'), findsOneWidget);
      expect(find.text('Grade 11 - STEM A'), findsWidgets);
      expect(find.text('Support Needed Student'), findsWidgets);
      await tester.tap(find.byTooltip('Open menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('My Classroom'));
      await tester.pumpAndSettle();
      expect(find.text('Your classrooms'), findsOneWidget);
      expect(find.text('Grade 11 - STEM A'), findsOneWidget);
      expect(find.text('General Biology 1'), findsOneWidget);
      await tester.tap(find.text('Grade 11 - STEM A'));
      await tester.pumpAndSettle();
      expect(find.text('0 students'), findsOneWidget);
      expect(find.text('Join code: ABCD2345'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('My Classroom'),
        ),
        findsOneWidget,
      );
      expect(find.text('Classroom quizzes'), findsNothing);
      expect(find.text('Create quiz'), findsNothing);
      expect(find.byTooltip('Open menu'), findsOneWidget);
      await tester.tap(find.byTooltip('Open menu'));
      await tester.pumpAndSettle();
      expect(find.text('Instructor Name'), findsNWidgets(profileDetailsCount));
      await tester.tap(find.byTooltip('Close menu'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Your classrooms'));
      await tester.tap(find.text('Your classrooms'));
      await tester.pumpAndSettle();
      expect(find.text('Your classrooms'), findsOneWidget);

      await tester.tap(find.byTooltip('Open profile menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.text('Instructor'), findsWidgets);
      expect(find.text('September 5, 2023'), findsOneWidget);

      await tester.tap(find.byTooltip('Open menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('My Classroom'));
      await tester.pumpAndSettle();
      expect(find.text('Your classrooms'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}

class _FakeInstructorTodoRepository implements InstructorTodoRepository {
  @override
  Future<List<InstructorTodoTask>> listTasks(int instructorId) async => [];

  @override
  Future<void> saveTasks(
    int instructorId,
    List<InstructorTodoTask> tasks,
  ) async {}
}

class _FakeInstructorReportsRepository implements InstructorReportsRepository {
  @override
  Future<List<InstructorReportClassroom>> loadReports() async => [
    InstructorReportClassroom(
      id: 'report-class',
      name: 'Grade 11 - STEM A',
      subject: 'General Biology 1',
      studentCount: 1,
      activityCount: 2,
      averageScore: 85,
      students: [
        InstructorReportStudent(
          id: 24,
          fullName: 'Report Student',
          email: 'student@example.com',
          role: 'student',
          joinedAt: DateTime(2025, 1, 10),
          createdAt: DateTime(2024, 9, 1),
          completedActivityCount: 2,
          totalActivityCount: 2,
          attemptCount: 2,
          averageScore: 85,
          generatedQuizCount: 3,
          personalAttemptCount: 5,
          personalAverageScore: 79,
          improvementPercentage: -18,
        ),
        InstructorReportStudent(
          id: 25,
          fullName: 'Support Needed Student',
          email: 'support@example.com',
          role: 'student',
          joinedAt: DateTime(2025, 2, 1),
          createdAt: DateTime(2024, 9, 1),
          completedActivityCount: 0,
          totalActivityCount: 2,
          attemptCount: 0,
          averageScore: null,
          generatedQuizCount: 0,
          personalAttemptCount: 0,
          personalAverageScore: null,
        ),
      ],
    ),
    InstructorReportClassroom(
      id: 'class-2',
      name: 'Grade 11 - STEM B',
      subject: 'General Biology 1',
      studentCount: 1,
      activityCount: 1,
      averageScore: 50,
      students: [
        InstructorReportStudent(
          id: 25,
          fullName: 'Support Needed Student',
          email: 'support@example.com',
          role: 'student',
          joinedAt: DateTime(2025, 2, 1),
          createdAt: DateTime(2024, 9, 1),
          completedActivityCount: 1,
          totalActivityCount: 1,
          attemptCount: 1,
          averageScore: 50,
          generatedQuizCount: 0,
          personalAttemptCount: 1,
          personalAverageScore: 50,
        ),
      ],
    ),
  ];
}

class _FakeClassroomRepository implements ClassroomRepository {
  @override
  Future<List<ClassroomStudentSummary>> classroomStudents(
    String classroomId,
  ) async => [];

  @override
  Future<List<ClassroomStudentSummary>> classroomClassmates(
    String classroomId,
  ) async => [];

  @override
  Future<void> removeClassroomStudent({
    required String classroomId,
    required int studentId,
  }) async {}

  @override
  Future<InstructorDashboardStats> getInstructorDashboardStats() async =>
      const InstructorDashboardStats(
        studentCount: 3,
        activeClassCount: 2,
        quizzesCreatedCount: 4,
        classroomPerformance: [
          ClassroomPerformance(
            name: 'Computer Networks',
            subject: 'Networking',
            studentCount: 32,
            averageScore: 82,
          ),
          ClassroomPerformance(
            name: 'Programming',
            subject: 'Computer Science',
            studentCount: 25,
            averageScore: 75,
          ),
          ClassroomPerformance(
            name: 'Database Systems',
            subject: 'Information Technology',
            studentCount: 28,
            averageScore: 68,
          ),
        ],
      );

  @override
  Future<ClassroomModel> joinClassroom({required String code}) async =>
      throw UnimplementedError();

  @override
  Future<ClassroomModel> createClassroom({
    required String subjectCode,
    required String iconKey,
  }) async => ClassroomModel(
    id: 'test-id',
    name: subjectCode,
    subject: subjectCode,
    code: 'ABCD2345',
    createdAt: DateTime.utc(2026),
    iconKey: iconKey,
  );

  @override
  Future<List<ClassroomModel>> listClassrooms() async => [
    ClassroomModel(
      id: 'test-id',
      name: 'Grade 11 - STEM A',
      subject: 'General Biology 1',
      code: 'ABCD2345',
      createdAt: DateTime.utc(2026),
      iconKey: 'book',
    ),
  ];

  @override
  Future<List<ClassroomModel>> listStudentClassrooms() async => [];

  @override
  Future<List<ClassroomSubjectOption>> listClassroomSubjects() async => const [
    ClassroomSubjectOption(code: 'SH1909', title: 'General Biology 1'),
  ];

  @override
  Future<void> invalidateClassroomCache() async {}

  @override
  Future<void> deleteClassroom(String classroomId) async {}
}

class _PendingDashboardStatsClassroomRepository
    extends _FakeClassroomRepository {
  final statsCompleter = Completer<InstructorDashboardStats>();

  @override
  Future<InstructorDashboardStats> getInstructorDashboardStats() =>
      statsCompleter.future;
}
