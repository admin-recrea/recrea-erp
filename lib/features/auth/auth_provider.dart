import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final authStateProvider = StreamProvider<AuthState>((ref) {
  return Supabase.instance.client.auth.onAuthStateChange;
});

// Cache en memoria del último usuario/rol para transiciones de 0ms entre módulos
final sidebarUserInfoProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  ref.watch(authStateProvider);

  final supabase = Supabase.instance.client;
  final user = supabase.auth.currentUser;

  if (user == null) {
    return {'roleLabel': '', 'subLabel': '', 'rawRole': 'none'};
  }

  try {
    // Ejecutamos la consulta del perfil y del alumno en PARALELO (ahorra la mitad del tiempo)
    final results = await Future.wait<dynamic>([
      supabase
          .from('profiles')
          .select('role, full_name')
          .eq('id', user.id)
          .maybeSingle(),
      supabase
          .from('student_parents')
          .select('student_id, students(id, first_names, last_names)')
          .eq('parent_id', user.id),
    ]);

    final profile = results[0] as Map<String, dynamic>?;
    final relList = List<Map<String, dynamic>>.from((results[1] as List?) ?? []);

    final rawRole = (profile?['role']?.toString() ?? '').trim().toLowerCase();
    final fullName = profile?['full_name']?.toString() ?? '';

    if (rawRole == 'maestra') {
      return {
        'roleLabel': 'Maestra',
        'subLabel': fullName.isNotEmpty ? fullName : 'Docente',
        'rawRole': 'maestra',
        'isParentUnlocked': true,
      };
    } else if (rawRole == 'padre') {
      String childName = '';
      final List<String> studentIds = [];
      for (final row in relList) {
        final st = row['students'];
        if (st != null) {
          if (childName.isEmpty) {
            childName = '${st['first_names'] ?? ''} ${st['last_names'] ?? ''}'.trim();
          }
          final sid = (st['id'] ?? row['student_id'])?.toString() ?? '';
          if (sid.isNotEmpty) studentIds.add(sid);
        }
      }

      bool hasApprovedPayment = false;
      if (studentIds.isNotEmpty) {
        try {
          final payRes = await supabase
              .from('payments')
              .select('id, status')
              .inFilter('student_id', studentIds)
              .eq('status', 'PAGADO')
              .limit(1);
          hasApprovedPayment = (payRes as List).isNotEmpty;
        } catch (_) {}
      }

      final bool hasStudent = studentIds.isNotEmpty;
      final bool isParentUnlocked = hasStudent && hasApprovedPayment;

      return {
        'roleLabel': 'Padre / Apoderado',
        'subLabel': childName.isNotEmpty
            ? childName
            : (fullName.isNotEmpty ? fullName : 'Familia Recrea'),
        'rawRole': 'padre',
        'hasStudent': hasStudent,
        'hasApprovedPayment': hasApprovedPayment,
        'isParentUnlocked': isParentUnlocked,
      };
    } else if (rawRole == 'admin') {
      return {
        'roleLabel': 'Admin',
        'subLabel': fullName.isNotEmpty ? fullName : 'Directora',
        'rawRole': 'admin',
        'isParentUnlocked': true,
      };
    }

    return {'roleLabel': '', 'subLabel': '', 'rawRole': 'none'};
  } catch (_) {
    return {'roleLabel': '', 'subLabel': '', 'rawRole': 'none'};
  }
});

// userRoleProvider lee directamente de sidebarUserInfoProvider sin hacer otra llamada a Supabase
final userRoleProvider = FutureProvider<String?>((ref) async {
  final info = await ref.watch(sidebarUserInfoProvider.future);
  final role = info['rawRole'];
  if (role == null || role == 'none' || role.isEmpty) return null;
  return role;
});