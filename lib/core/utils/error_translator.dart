import 'package:supabase_flutter/supabase_flutter.dart';

/// Traduce cualquier excepción técnica de Supabase, PostgreSQL, Auth o red
/// en un mensaje claro, amigable y comprensible para el usuario final.
class ErrorTranslator {
  static String translate(Object error, {String? fallback}) {
    final String defaultMsg =
        fallback ?? 'Ocurrió un inconveniente inesperado. Por favor, inténtalo nuevamente.';

    // 1. Errores de Autenticación (Login / Sesión / Registro)
    if (error is AuthException) {
      final msg = error.message.toLowerCase();
      final code = (error.code ?? '').toLowerCase();

      if (msg.contains('invalid login credentials') ||
          code == 'invalid_credentials') {
        return 'Correo o contraseña incorrectos. Verifica tus datos e inténtalo nuevamente.';
      }
      if (msg.contains('email not confirmed') || code == 'email_not_confirmed') {
        return 'Tu correo aún no ha sido confirmado. Revisa tu bandeja de entrada.';
      }
      if (msg.contains('user not found') || code == 'user_not_found') {
        return 'Correo incorrecto. No encontramos una cuenta registrada con ese correo.';
      }
      if (msg.contains('invalid email') ||
          msg.contains('unable to validate email') ||
          code == 'validation_failed') {
        return 'El formato del correo electrónico no es válido.';
      }
      if (msg.contains('user already registered') ||
          msg.contains('already exists') ||
          code == 'user_already_exists') {
        return 'Ya existe una cuenta registrada con este correo electrónico.';
      }
      if (msg.contains('password should be at least') ||
          code == 'weak_password') {
        return 'La contraseña debe tener al menos 6 caracteres.';
      }
      if (msg.contains('rate limit') ||
          msg.contains('too many requests') ||
          code == 'over_request_rate_limit') {
        return 'Demasiados intentos seguidos. Espera un minuto y vuelve a intentarlo.';
      }
      if (msg.contains('network') ||
          msg.contains('socket') ||
          msg.contains('failed to fetch')) {
        return 'Sin conexión a internet. Verifica tu red e inténtalo nuevamente.';
      }
      return 'No se pudo iniciar sesión. Verifica tu correo y contraseña.';
    }

    // 2. Errores de Base de Datos (PostgreSQL / PostgrestException)
    if (error is PostgrestException) {
      final code = (error.code ?? '').toUpperCase();
      final msg = error.message.toLowerCase();

      if (code == '23505' || msg.contains('duplicate key')) {
        if (msg.contains('dni')) {
          return 'Este número de DNI ya se encuentra registrado en el sistema.';
        }
        if (msg.contains('email') || msg.contains('correo')) {
          return 'Este correo electrónico ya está registrado.';
        }
        return 'Este registro ya existe en el sistema.';
      }
      if (code == '23503' || msg.contains('foreign key')) {
        return 'No se puede completar la acción porque este registro está vinculado a otros datos.';
      }
      if (code == '23502' || msg.contains('not-null')) {
        return 'Faltan completar algunos datos obligatorios.';
      }
      if (code == '22P02' || msg.contains('invalid input syntax')) {
        return 'Alguno de los datos ingresados tiene un formato incorrecto. Revísalos por favor.';
      }
      if (code == '42501' ||
          msg.contains('permission denied') ||
          msg.contains('row-level security')) {
        return 'No tienes permisos suficientes para realizar esta acción.';
      }
      if (code == 'PGRST116') {
        return 'No se encontró el registro solicitado.';
      }
      return defaultMsg;
    }

    // 3. Errores de Almacenamiento (StorageException)
    if (error is StorageException) {
      return 'No se pudo subir o cargar el archivo. Verifica tu conexión e inténtalo de nuevo.';
    }

    // 4. Análisis genérico por texto (sin exponer nunca el texto crudo de Postgres/Socket/ClientException)
    final raw = error.toString().toLowerCase();
    if (raw.contains('socketexception') ||
        raw.contains('failed host lookup') ||
        raw.contains('failed to fetch') ||
        raw.contains('clientexception') ||
        raw.contains('connection refused') ||
        raw.contains('network is unreachable')) {
      return 'No hay conexión con el servidor. Verifica tu conexión a internet.';
    }
    if (raw.contains('timeout') || raw.contains('timed out')) {
      return 'La conexión tardó demasiado tiempo. Inténtalo nuevamente.';
    }
    if (raw.contains('invalid login credentials')) {
      return 'Correo o contraseña incorrectos. Verifica tus datos e inténtalo nuevamente.';
    }
    if (raw.contains('format exception') || raw.contains('formatexception')) {
      return 'El formato de uno de los datos ingresados no es válido.';
    }

    return defaultMsg;
  }
}
