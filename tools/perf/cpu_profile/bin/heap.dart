/// Heap of every isolate of a running profile build: used and capacity, then the classes with the most bytes (after a
/// full GC). The app must run with the VM service on [port] (tools/perf/profile.ps1 -Heap).
/// Usage: dart run bin/heap.dart PORT AFTER_S [TOP]
import 'dart:io';

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

Future<void> main(List<String> args) async {
  final port = int.parse(args[0]);
  final after = int.parse(args[1]);
  final top = args.length > 2 ? int.parse(args[2]) : 30;
  VmService? vm;
  for (var i = 0; i < 100 && vm == null; i++) {
    try {
      vm = await vmServiceConnectUri('ws://127.0.0.1:$port/ws');
    } on Object {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
  if (vm == null) {
    stderr.writeln('no VM service on $port');
    exit(1);
  }
  await Future<void>.delayed(Duration(seconds: after));
  final info = await vm.getVM();
  String mb(int? b) => '${((b ?? 0) / 1048576).toStringAsFixed(1)} MB';
  for (final g in info.isolateGroups ?? <IsolateGroupRef>[]) {
    final u = await vm.getIsolateGroupMemoryUsage(g.id!);
    stdout.writeln('group ${g.name}: heap used ${mb(u.heapUsage)} capacity ${mb(u.heapCapacity)} external ${mb(u.externalUsage)}');
  }
  for (final i in info.isolates ?? <IsolateRef>[]) {
    final p = await vm.getAllocationProfile(i.id!, gc: true);
    final u = p.memoryUsage!;
    stdout.writeln('isolate ${i.name}: heap used ${mb(u.heapUsage)} capacity ${mb(u.heapCapacity)} external ${mb(u.externalUsage)}');
    final members = [...?p.members]..sort((a, b) => (b.bytesCurrent ?? 0) - (a.bytesCurrent ?? 0));
    for (final m in members.take(top)) {
      stdout.writeln('  ${mb(m.bytesCurrent).padLeft(9)}  ${'${m.instancesCurrent}'.padLeft(8)}  ${m.classRef?.name}  ${m.classRef?.library?.uri ?? ''}');
    }
  }
  await vm.dispose();
}
