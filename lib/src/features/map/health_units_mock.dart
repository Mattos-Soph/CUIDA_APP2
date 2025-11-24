import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// --- MODELOS DE DADOS ---

class MedicamentoEstoque {
  final int idMedicamento;
  final String nomeMedicamento;
  final int quantidade;
  final int? idLote;
  final String? lote;
  final DateTime? dataVencimento;

  MedicamentoEstoque({
    required this.idMedicamento,
    required this.nomeMedicamento,
    required this.quantidade,
    this.idLote,
    this.lote,
    this.dataVencimento,
  });
}

class Agendamento {
  final String descricao;
  final int quantidade;
  final DateTime dataEntrega;
  final String hora;
  final String status;

  Agendamento({
    required this.descricao,
    required this.quantidade,
    required this.dataEntrega,
    required this.hora,
    required this.status,
  });

  factory Agendamento.fromMap(Map<String, dynamic> map) {
    return Agendamento(
      descricao: map['descricao']?.toString() ??
          map['observacao']?.toString() ??
          'Agendamento',
      quantidade: (map['quantidade'] as num?)?.toInt() ?? 0,
      dataEntrega: DateTime.tryParse(map['data_entrega']?.toString() ?? '') ??
          DateTime.now(),
      hora: map['hora_entrega']?.toString() ?? map['hora']?.toString() ?? '',
      status: map['status']?.toString() ?? 'pendente',
    );
  }
}

class UnidadeSaude {
  final int id;
  final String nome;
  final String endereco;
  final String telefone;
  final LatLng coordenadas;
  final List<MedicamentoEstoque> estoque;
  final List<Agendamento> agendamentos;
  final String? horaAbertura;
  final String? horaFechamento;

  UnidadeSaude({
    required this.id,
    required this.nome,
    required this.endereco,
    required this.telefone,
    required this.coordenadas,
    required this.estoque,
    required this.agendamentos,
    this.horaAbertura,
    this.horaFechamento,
  });
}

// --- FUNÇÃO DE ACESSO AO SUPABASE ---

Future<List<UnidadeSaude>> carregarUnidadesDoSupabase({int? unidadeId}) async {
  final supabase = Supabase.instance.client;

  try {
    // 1. Consulta para a tabela 'unidade' (Filtrada pela unidade do usuário)
    PostgrestFilterBuilder queryUnidades = supabase.from('unidade').select();

    if (unidadeId != null && unidadeId > 0) {
      queryUnidades = queryUnidades.eq('id_unidade', unidadeId);
    }

    final resUnidades = await queryUnidades;
    final unidadesRaw = (resUnidades as List<dynamic>?) ?? [];

    if (unidadesRaw.isEmpty) {
      return <UnidadeSaude>[];
    }

    final List<int> idsUnidadesEncontradas =
        unidadesRaw.map((u) => u['id_unidade'] as int).toList();

    // 2. Consulta para a tabela 'estoque'
    final resEstoques = await supabase
        .from('estoque')
        .select()
        .filter('id_unidade', 'in', idsUnidadesEncontradas);
    final estoquesRaw = (resEstoques as List<dynamic>?) ?? [];

    // 3. Consulta para 'lote' (Busca apenas lotes referenciados pelo estoque)
    final List<int> idsLotesEnvolvidos =
        estoquesRaw.map((e) => e['id_lote']).whereType<int>().toSet().toList();

    final Map<int, Map<String, dynamic>> lotePorId = {};
    if (idsLotesEnvolvidos.isNotEmpty) {
      final resLotes = await supabase
          .from('lote')
          .select()
          .filter('id_lote', 'in', idsLotesEnvolvidos);
      final lotesRaw = (resLotes as List<dynamic>?) ?? [];
      for (var l in lotesRaw) {
        final mapL = Map<String, dynamic>.from(l as Map<String, dynamic>);
        final id = mapL['id_lote'] as int?;
        if (id != null) lotePorId[id] = mapL;
      }
    }

    // 4. Consulta para 'medicamento' (Busca medicamentos referenciados por lote ou estoque direto)
    final List<int> idsMedicamentosLote = lotePorId.values
        .map((l) => l['id_medicamento'])
        .whereType<int>()
        .toList();

    final List<int> idsMedicamentosEstoqueDireto =
        estoquesRaw.map((e) => e['id_medicamento']).whereType<int>().toList();

    final List<int> todosIdsMedicamentos =
        (idsMedicamentosLote + idsMedicamentosEstoqueDireto).toSet().toList();

    final Map<int, Map<String, dynamic>> medPorId = {};
    if (todosIdsMedicamentos.isNotEmpty) {
      final resMedicamentos = await supabase
          .from('medicamento')
          .select()
          .filter('id_medicamento', 'in', todosIdsMedicamentos);
      final medicamentosRaw = (resMedicamentos as List<dynamic>?) ?? [];
      for (var m in medicamentosRaw) {
        final mapM = Map<String, dynamic>.from(m as Map<String, dynamic>);
        final id = mapM['id_medicamento'] as int?;
        if (id != null) medPorId[id] = mapM;
      }
    }

    // --- MAPEAR ESTOQUE POR UNIDADE ---

    final Map<int, List<Map<String, dynamic>>> estoquesPorUnidade = {};
    for (var e in estoquesRaw) {
      final mapE = Map<String, dynamic>.from(e as Map<String, dynamic>);
      final idUn = mapE['id_unidade'] as int?;
      if (idUn == null) continue;
      estoquesPorUnidade.putIfAbsent(idUn, () => []).add(mapE);
    }

    final List<UnidadeSaude> resultado = [];

    for (var u in unidadesRaw) {
      final mapU = Map<String, dynamic>.from(u as Map<String, dynamic>);
      final id = mapU['id_unidade'] as int? ?? 0;
      if (id == 0) continue;

      final nome = mapU['nome_unidade']?.toString() ?? '';
      final endereco = mapU['endereco']?.toString() ?? '';
      final telefone = mapU['telefone']?.toString() ?? '';
      final horaAbertura = mapU['hora_abertura']?.toString();
      final horaFechamento = mapU['hora_fechamento']?.toString();

      // Mapeamento de Coordenadas mais seguro
      double lat = 0.0, lng = 0.0;
      try {
        lat = double.tryParse(
                (mapU['latitude'] ?? '0').toString().replaceAll(',', '.')) ??
            0.0;
        lng = double.tryParse(
                (mapU['longitude'] ?? '0').toString().replaceAll(',', '.')) ??
            0.0;
      } catch (_) {/* Ignora erro de parse */}
      final coordenadas = LatLng(lat, lng);

      final rawEstoquesDaUnidade = estoquesPorUnidade[id] ?? [];
      final List<MedicamentoEstoque> estoque = [];

      for (var e in rawEstoquesDaUnidade) {
        final idLote = e['id_lote'] as int?;
        final quantidade = (e['quantidade'] as num?)?.toInt() ?? 0;
        final idMedEstoque =
            e['id_medicamento'] as int?; // Pode vir direto do estoque

        String nomeMed = 'Medicamento Desconhecido';
        String? loteStr;
        DateTime? dataVenc;
        int idMed = idMedEstoque ?? 0;

        if (idLote != null && lotePorId.containsKey(idLote)) {
          final lote = lotePorId[idLote]!;
          loteStr = lote['lote']?.toString();
          final dv = lote['data_vencimento']?.toString();
          if (dv != null && dv.isNotEmpty) dataVenc = DateTime.tryParse(dv);

          final midLote = lote['id_medicamento'] as int?;
          if (midLote != null && medPorId.containsKey(midLote)) {
            nomeMed = medPorId[midLote]!['nome']?.toString() ?? nomeMed;
            idMed = midLote;
          }
        } else if (idMedEstoque != null && medPorId.containsKey(idMedEstoque)) {
          // Caso haja medicamento direto no estoque sem referência a lote
          nomeMed = medPorId[idMedEstoque]!['nome']?.toString() ?? nomeMed;
        }

        if (quantidade > 0) {
          estoque.add(MedicamentoEstoque(
            idMedicamento: idMed,
            nomeMedicamento: nomeMed,
            quantidade: quantidade,
            idLote: idLote,
            lote: loteStr,
            dataVencimento: dataVenc,
          ));
        }
      }

      resultado.add(UnidadeSaude(
        id: id,
        nome: nome,
        endereco: endereco,
        telefone: telefone,
        coordenadas: coordenadas,
        estoque: estoque,
        agendamentos: [], // Agendamentos não são carregados neste escopo
        horaAbertura: horaAbertura,
        horaFechamento: horaFechamento,
      ));
    }

    return resultado;
  } catch (e) {
    print('ERRO ao carregar unidades do Supabase: $e');
    return <UnidadeSaude>[];
  }
}
