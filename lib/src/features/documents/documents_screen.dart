import 'package:flutter/material.dart';
import 'package:cuida_app/src/core/theme/app_colors.dart';
import 'package:iconsax/iconsax.dart';
import 'package:cuida_app/src/services/document_service.dart';
import 'package:open_file/open_file.dart';
import 'package:http/http.dart' as http;
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:open_file/open_file.dart';



class Document {
  final String title;
  final String type; // 'Nota Fiscal', 'Relatório', 'Laudo', 'Receita'
  final String date;
  final String ref; // Número da Nota, ID do Relatório, etc.
  final IconData icon;
  final Color color;

  Document({
    required this.title,
    required this.type,
    required this.date,
    required this.ref,
    required this.icon,
    required this.color,
  });
}

class DocumentsScreen extends StatefulWidget {
  const DocumentsScreen({super.key});

  @override
  State<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends State<DocumentsScreen> {
  final Color primaryColor = Colors.blue.shade700;

  // Dados MOCK de documentos
  final List<Document> _allDocuments = [
    Document(
        title: 'NF-e 0012345',
        type: 'Nota Fiscal',
        date: '01/11/2025',
        ref: 'ABC12345',
        icon: Iconsax.document_text_1,
        color: Colors.blue.shade600),
    Document(
        title: 'Relatório Mensal Estoque Nov',
        type: 'Relatório',
        date: '31/08/2025',
        ref: 'REL-NOV-25',
        icon: Iconsax.document,
        color: Colors.green.shade600),
    Document(
        title: 'Laudo de Auditoria Q2 2025',
        type: 'Laudo',
        date: '15/07/2025',
        ref: 'AUDIT-Q2',
        icon: Iconsax.document_favorite,
        color: Colors.orange.shade600),
    Document(
        title: 'NF-e 0012346',
        type: 'Nota Fiscal',
        date: '05/09/2025',
        ref: 'DEF67890',
        icon: Iconsax.document_text_1,
        color: Colors.blue.shade600),
    Document(
        title: 'Relatório de Saídas Set',
        type: 'Relatório',
        date: '30/09/2025',
        ref: 'REL-SET-23',
        icon: Iconsax.document,
        color: Colors.green.shade600),
  ];

  List<Document> _filteredDocuments = [];
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _filteredDocuments = _allDocuments;
    _searchController.addListener(_filterDocuments);
  }

  void _filterDocuments() {
    final query = _searchController.text.toLowerCase();
    setState(() {
      _filteredDocuments = _allDocuments.where((doc) {
        return doc.title.toLowerCase().contains(query) ||
            doc.type.toLowerCase().contains(query) ||
            doc.ref.toLowerCase().contains(query);
      }).toList();
    });
  }

  @override
  void dispose() {
    _searchController.removeListener(_filterDocuments);
    _searchController.dispose();
    super.dispose();
  }

  String _resolveEndpoint(Document doc) {
    final t = doc.type.toLowerCase();

    if (t.contains('nota') || t.contains('nf')) {
      return 'gerar_nfe';
    }

    // aceitar variações 'Relatório Mensal' ou 'Relatório de Saídas'
    if (t.contains('mensal') || t == 'relatório') {
      return 'gerar_relatorio_mensal';
    }

    if (t.contains('saídas') || t.contains('saidas')) {
      return 'gerar_relatorio_saidas';
    }

    if (t.contains('laudo') || t.contains('auditoria')) {
      return 'gerar_laudo_auditoria';
    }

    // fallback
    return 'gerar_relatorio_mensal';
  }


  void _openDocument(Document doc) async {
    String baseUrl = "https://cuida-api-backend.onrender.com";

    // Definir a rota baseada no tipo do documento
    String endpoint = "";

    if (doc.type == "Relatório") {
      if (doc.title.contains("Mensal")) {
        endpoint = "/gerar_relatorio_mensal";
      } else if (doc.title.contains("Saídas")) {
        endpoint = "/gerar_relatorio_saidas";
      }
    } else if (doc.type == "Nota Fiscal") {
      endpoint = "/gerar_nfe";
    } else if (doc.type == "Laudo") {
      endpoint = "/gerar_laudo_auditoria";
    }

    // Mostrar carregando
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text("Baixando PDF..."),
        duration: Duration(seconds: 2),
      ),
    );

    try {
      final response = await http.get(Uri.parse(baseUrl + endpoint));

      if (response.statusCode == 200) {
        final bytes = response.bodyBytes;

        final dir = await getApplicationDocumentsDirectory();
        final file = File("${dir.path}/${doc.ref}.pdf");

        await file.writeAsBytes(bytes);

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("PDF baixado com sucesso!")),
        );

        OpenFile.open(file.path);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Erro ao gerar documento no servidor")),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Erro: $e")),
      );
    }
  }


  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(
        title: const Text('Documentos e Registros',
            style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Barra de Pesquisa Otimizada
          Padding(
            padding: const EdgeInsets.only(
                top: 16.0, left: 16.0, right: 16.0, bottom: 8.0),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Buscar por título, tipo ou referência...',
                prefixIcon:
                    Icon(Iconsax.search_normal_1, color: Colors.grey.shade600),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: primaryColor.withOpacity(0.5)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: primaryColor, width: 2),
                ),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(
                    vertical: 15.0, horizontal: 20.0),
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.only(left: 16.0, bottom: 8.0),
            child: Text(
              _filteredDocuments.isEmpty
                  ? 'Nenhum documento encontrado.'
                  : 'Exibindo ${_filteredDocuments.length} documentos recentes:',
              style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
            ),
          ),

          // Lista de Documentos
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: _filteredDocuments.length,
              itemBuilder: (context, index) {
                final doc = _filteredDocuments[index];

                // Determinando a cor da borda baseado no tipo
                final Color borderColor = doc.color.withOpacity(0.4);

                return Card(
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  elevation: 4,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: borderColor, width: 1.5),
                  ),
                  color: Colors.white,
                  child: ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                    leading: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: doc.color.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(doc.icon, color: doc.color, size: 28),
                    ),
                    title: Text(
                      doc.title,
                      style: TextStyle(
                          fontWeight: FontWeight.w700, color: Colors.black87),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        Text(
                          doc.type,
                          style: TextStyle(
                              fontWeight: FontWeight.w500, color: doc.color),
                        ),
                        Text(
                          'Ref: ${doc.ref} | Data: ${doc.date}',
                          style: TextStyle(
                              fontSize: 12, color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                    trailing: const Icon(Iconsax.arrow_right_3,
                        size: 20, color: Colors.grey),
                    onTap: () => _openDocument(doc),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
