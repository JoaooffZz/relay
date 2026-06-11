<p align="center">
  <img src="assets/relay_logo.png" width="300px" alt="Relay Logo">
</p>
<h2 align="center">Offline-First Job Queue for Dart & Flutter</h2>

<p align="center">
  <a href="https://pub.dev/packages/relay">
    <img src="https://img.shields.io/badge/pub.dev-relay-00FF66?labelColor=333940&logo=dart">
  </a>
  <img src="https://img.shields.io/badge/platform-flutter%20%7C%20dart-00FF66?labelColor=333940">
  <img src="https://img.shields.io/badge/license-Apache%202.0-00FF66?labelColor=333940">
</p>

---

O **Relay** é uma biblioteca de fila de tarefas (Job Queue) offline-first de alta performance construída para Dart e Flutter. Ele garante que suas ações assíncronas em segundo plano (como sincronizar dados com o servidor, enviar logs, analytics ou upload de arquivos) sejam executadas com total confiabilidade, mesmo quando o dispositivo estiver offline.

### 🎯 Para quem é destinado?
Desenvolvedores Flutter e Dart que criam aplicativos modernos e dinâmicos e necessitam de resiliência total no gerenciamento de requisições e processamento de tarefas em segundo plano. Se o seu aplicativo precisa continuar funcionando perfeitamente em áreas sem internet e sincronizar tudo de forma transparente quando a conexão voltar, o Relay foi feito para você.

---

## Recursos Principais 🌟

- **🔌 Conexão Inteligente (Offline-First):** Monitora automaticamente o estado da rede usando `connectivity_plus` e pausa/retoma o processamento da fila conforme necessário.
- **🔄 Retry Automático com Backoff:** Suporta estratégias de retentativa Fixa, Linear ou Exponencial para lidar com falhas temporárias de rede.
- **⚡ Fila por Prioridades:** Execute tarefas críticas primeiro com as prioridades `low`, `normal` ou `high`.
- **🔑 Garantia de Idempotência:** Evite duplicação acidental de jobs fornecendo uma chave de idempotência exclusiva.
- **⏳ Agendamento com Delay:** Defina atrasos opcionais para a execução de tarefas específicas.
- **📊 Atualizações em Tempo Real (Streams):** Ouça o estado do processamento da fila através de streams de eventos reativas.
- **💾 Persistência Segura:** Utiliza Drift/SQLite de alta performance sob o capô para persistir e recuperar tarefas entre reinicializações do app.

---

## Começando Rápido 🚀

### 1. 🔗 Adicione as Dependências

Adicione `relay` ao seu arquivo `pubspec.yaml`:

```yaml
dependencies:
  relay_job_queue: ^1.0.0
```

### 2. 🏡 Inicialize o Relay

Configure a biblioteca no ponto de entrada do seu aplicativo (`main.dart`):

```dart
import 'package:flutter/material.dart';
import 'package:relay_job_queue/relay_job_queue.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Inicializa a fila de tarefas global do Relay
  await Relay.init(
    config: RelayConfig(
      maxRetries: 3, // Máximo de tentativas antes de um job falhar definitivamente (Dead status)
      retryBackoff: BackoffStrategy.exponential(
        base: const Duration(seconds: 2),
      ),
      logLevel: RelayLogLevel.debug, // Logs completos para desenvolvimento
    ),
  );

  runApp(const MyApp());
}
```

---

## 🛠️ Como Usar o Relay

### 📦 Definindo um Payload de Tarefa
Toda tarefa precisa de um payload que implemente `.toJson()` e `.fromJson()` para ser salvo com segurança no banco de dados.

```dart
class SyncPayload {
  final String userId;
  final String action;

  SyncPayload({required this.userId, required this.action});

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'action': action,
  };

  factory SyncPayload.fromJson(Map<String, dynamic> json) => SyncPayload(
    userId: json['userId'] as String,
    action: json['action'] as String,
  );
}
```

### 🏁 1. Registrar o Job Handler
Defina como cada tipo de tarefa deve ser processado. Faça isso logo após a inicialização no seu `main.dart`:

```dart
Relay.register<SyncPayload>(
  jobType: 'sync_user_action',
  handler: (payload) async {
    // O código aqui executa de forma assíncrona
    // Caso ocorra uma exceção, o Relay cuida da retentativa com backoff
    await api.sendAction(payload.userId, payload.action);
    print('✅ Ação sincronizada com sucesso!');
  },
  fromJson: SyncPayload.fromJson,
);
```

> 💡 **Dica:** Se o handler lançar uma `RelayFatalException`, o job será movido diretamente para o status `dead`, sem gastar tentativas de retentativa à toa (útil para erros HTTP 400 Bad Request, por exemplo).

### 🚀 2. Enviar/Agendar Jobs (Enqueue)
Adicione novos jobs à fila a qualquer momento. O Relay se encarrega de processar tudo imediatamente ou assim que a internet estiver disponível.

```dart
final jobId = await Relay.enqueue<SyncPayload>(
  jobType: 'sync_user_action',
  payload: SyncPayload(userId: '123', action: 'like_post'),
  priority: JobPriority.high, // Prioridade da tarefa
  delay: const Duration(seconds: 5), // (Opcional) Atraso para iniciar a execução
  idempotencyKey: 'post_like_123_unique', // (Opcional) Evita filas duplicadas
);
```

### 📡 3. Ouvir Eventos via Stream
Fique por dentro de tudo o que acontece na fila de tarefas ouvindo a stream `Relay.events`:

```dart
Relay.events.listen((event) {
  switch (event) {
    case JobSucceeded(:final jobId, :final jobType):
      print('✅ Job Sucedido: $jobType ($jobId)');
    case JobFailed(:final jobId, :final jobType, :final error, :final attempt):
      print('❌ Job Falhou ($jobType): $error (Tentativa $attempt)');
    case JobDead(:final jobId, :final jobType):
      print('💀 Job Morto (Tentativas esgotadas): $jobType ($jobId)');
    case QueueDrained():
      print('🔋 Fila totalmente limpa e vazia!');
  }
});
```

---

## 🎨 Integração UI: RelayJobBuilder

Para atualizar a interface do usuário com o status de uma tarefa específica em tempo real, use o widget `RelayJobBuilder`:

```dart
RelayJobBuilder(
  jobId: myJobId,
  builder: (context, job) {
    if (job == null) {
      return const Text('Tarefa pendente ou concluída.');
    }
    
    return Column(
      children: [
        Text('Status: ${job.status.name.toUpperCase()}'),
        Text('Tentativas: ${job.retries}'),
        if (job.lastError != null)
          Text('Erro: ${job.lastError}', style: TextStyle(color: Colors.red)),
      ],
    );
  },
);
```

---

## 🎮 Brincando com o Playground

Preparamos uma interface de teste incrível em estilo **Neubrutalist** para você testar todas as funcionalidades do Relay de maneira visual e interativa.

<p align="center">
  <sub>Veja a fila funcionando, simule queda de internet, crie tarefas que falham propositalmente e acompanhe o log de eventos em tempo real!</sub>
</p>

### Como Executar o Playground:

1. Certifique-se de que possui um emulador ou dispositivo conectado.
2. Execute o comando abaixo no terminal da raiz do projeto:

```bash
flutter run test/playground.dart
```

*O playground é totalmente responsivo para celulares, tablets e desktop!*

---

## 📜 Licença

```
Copyright 2026 Relay Team

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
```
