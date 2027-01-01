import 'package:http/http.dart' as http;

import '../auth/supabase_api.dart';
import '../credential_store/credential_config.dart';
import '../functions/function_response.dart';

class TeamsApi extends SupabaseApi {
  TeamsApi(
    AuthProfile profile, {
    http.Client? client,
    super.timeout = const Duration(seconds: 65),
  }) : super(profile, client ?? http.Client());

  Future<FunctionResponse> getTeams() async {
    try {
      final teams = <Map<String, dynamic>>[];
      while (true) {
        final page =
            await request(
                  '/rest/v1/teams',
                  query: {
                    'select':
                        'id,name,createdAt:created_at,updatedAt:updated_at',
                    'order': 'id.asc',
                    'limit': '100',
                    if (teams.isNotEmpty) 'id': 'gt.${teams.last['id']}',
                  },
                )
                as List;
        for (final row in page.cast<Map<String, dynamic>>()) {
          teams.add({...row, 'members': <String>[]});
        }
        if (page.length < 100) break;
      }
      return FunctionResponse(200, {'success': true, 'teams': teams});
    } on SupabaseRequestException catch (error) {
      return FunctionResponse(error.status, null);
    }
  }
}
