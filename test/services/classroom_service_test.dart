import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:thesis_repo_renew/services/auth_service.dart';
import 'package:thesis_repo_renew/services/classroom_service.dart';
import 'package:thesis_repo_renew/services/data_cache.dart';

void main() {
  setUp(DataCache.clear);
  tearDown(DataCache.clear);

  test('student classroom list stays cached until invalidated', () async {
    var listCalls = 0;
    final client = _supabaseClient((request) async {
      if (request.url.path.endsWith('/list_student_classrooms')) {
        listCalls++;
        return _jsonResponse([_classroomRow(name: 'Load $listCalls')], request);
      }
      if (request.url.path.endsWith('/join_classroom')) {
        return _jsonResponse(_classroomRow(), request);
      }
      return http.Response('Unexpected request', 404, request: request);
    });
    final authService = _TestAuthService(client);
    final service = ClassroomService(client: client, authService: authService);
    final otherService = ClassroomService(
      client: client,
      authService: authService,
    );

    final firstRead = await service.listStudentClassrooms();
    final cachedRead = await otherService.listStudentClassrooms();
    expect(listCalls, 1);
    expect(cachedRead, same(firstRead));
    expect(cachedRead.single.name, 'Load 1');

    await service.invalidateClassroomCache();
    final refreshedRead = await service.listStudentClassrooms();
    expect(listCalls, 2);
    expect(refreshedRead.single.name, 'Load 2');

    await service.listStudentClassrooms();
    expect(listCalls, 2);

    await service.joinClassroom(code: 'abc123');
    await service.listStudentClassrooms();
    expect(listCalls, 3);

    await client.dispose();
  });
}

http.Response _jsonResponse(Object body, http.Request request) => http.Response(
  jsonEncode(body),
  200,
  request: request,
  headers: {'content-type': 'application/json'},
);

SupabaseClient _supabaseClient(
  Future<http.Response> Function(http.Request request) handler,
) => SupabaseClient(
  'https://example.supabase.co',
  'test-anon-key',
  httpClient: MockClient(handler),
);

Map<String, dynamic> _classroomRow({String name = 'Biology'}) => {
  'id': 'classroom-id',
  'name': name,
  'subject': 'Science',
  'code': 'ABC123',
  'created_at': '2026-10-16T05:00:00Z',
};

class _TestAuthService extends AuthService {
  _TestAuthService(SupabaseClient client) : super(client: client);

  @override
  Future<String?> getSessionToken() async => 's' * 40;
}
