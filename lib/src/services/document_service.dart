// lib/src/services/document_service.dart
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class DocumentService {
  // Base do seu backend Render
  static const String baseUrl = 'https://cuida-api-backend.onrender.com';

  /// Faz GET e salva num arquivo temporário. Retorna o File salvo.
  static Future<File> downloadPdf(String endpoint, {String? fileName}) async {
    final uri = Uri.parse('$baseUrl/$endpoint');

    final response = await http.get(uri);

    if (response.statusCode != 200) {
      // Lança com código e corpo para facilitar debug
      throw Exception('Falha ao baixar ($endpoint): ${response.statusCode}');
    }

    final dir = await getTemporaryDirectory();
    final safeName = fileName ?? endpoint.replaceAll(RegExp(r'[^A-Za-z0-9\-\._]'), '_');
    final path = '${dir.path}/$safeName.pdf';
    final file = File(path);
    await file.writeAsBytes(response.bodyBytes);
    return file;
  }
}
