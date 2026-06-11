import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:clock/clock.dart';
import 'job.dart';

part 'database.g.dart';

@DataClassName('RelayJobData')
class RelayJobTable extends Table {
  TextColumn get id => text()();
  TextColumn get jobType => text()();
  TextColumn get payload => text()();
  IntColumn get priority => intEnum<JobPriority>()();
  IntColumn get status => intEnum<JobStatus>()();
  IntColumn get retries => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get nextRetryAt => dateTime().nullable()();
  TextColumn get idempotencyKey => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [RelayJobTable])
class RelayDatabase extends _$RelayDatabase {
  RelayDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection('relay_queue'));

  @override
  int get schemaVersion => 1;

  Future<int> insertJob(RelayJobTableCompanion companion) =>
      into(relayJobTable).insert(companion);

  Future<int> updateJob(RelayJobTableCompanion companion) =>
      (update(relayJobTable)..where((t) => t.id.equals(companion.id.value))).write(companion);

  Future<int> deleteJob(String id) =>
      (delete(relayJobTable)..where((t) => t.id.equals(id))).go();

  Future<RelayJobData?> getJob(String id) =>
      (select(relayJobTable)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<List<RelayJobData>> getAllJobs() =>
      select(relayJobTable).get();

  Future<RelayJobData?> getJobByIdempotencyKey(String idempotencyKey) =>
      (select(relayJobTable)
            ..where((t) =>
                t.idempotencyKey.equals(idempotencyKey) &
                t.status.isIn([
                  JobStatus.pending.index,
                  JobStatus.failed.index,
                  JobStatus.running.index
                ])))
          .getSingleOrNull();

  Future<int> clearJobs({JobStatus? status}) {
    if (status != null) {
      return (delete(relayJobTable)..where((t) => t.status.equals(status.index))).go();
    } else {
      return delete(relayJobTable).go();
    }
  }

  Future<List<RelayJobData>> getJobsToProcess() {
    final now = clock.now();
    return (select(relayJobTable)
          ..where((t) {
            final isPendingReady = t.status.equals(JobStatus.pending.index) &
                (t.nextRetryAt.isNull() | t.nextRetryAt.isSmallerOrEqualValue(now));
            final isFailedReady = t.status.equals(JobStatus.failed.index) &
                t.nextRetryAt.isSmallerOrEqualValue(now);
            return isPendingReady | isFailedReady;
          })
          ..orderBy([
            (t) => OrderingTerm(expression: t.priority, mode: OrderingMode.desc),
            (t) => OrderingTerm(expression: t.createdAt, mode: OrderingMode.asc),
          ]))
        .get();
  }
}

LazyDatabase _openConnection(String dbName) {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, '$dbName.sqlite'));
    return NativeDatabase(file);
  });
}

RelayJob relayJobFromData(RelayJobData data) {
  return RelayJob(
    id: data.id,
    jobType: data.jobType,
    payload: jsonDecode(data.payload) as Map<String, dynamic>,
    priority: data.priority,
    status: data.status,
    retries: data.retries,
    lastError: data.lastError,
    nextRetryAt: data.nextRetryAt,
    idempotencyKey: data.idempotencyKey,
    createdAt: data.createdAt,
    updatedAt: data.updatedAt,
  );
}

RelayJobTableCompanion relayJobToCompanion(RelayJob job) {
  return RelayJobTableCompanion(
    id: Value(job.id),
    jobType: Value(job.jobType),
    payload: Value(jsonEncode(job.payload)),
    priority: Value(job.priority),
    status: Value(job.status),
    retries: Value(job.retries),
    lastError: Value(job.lastError),
    nextRetryAt: Value(job.nextRetryAt),
    idempotencyKey: Value(job.idempotencyKey),
    createdAt: Value(job.createdAt),
    updatedAt: Value(job.updatedAt),
  );
}
