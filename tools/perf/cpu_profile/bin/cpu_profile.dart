/// Collects CPU samples of the main isolate of a running profile build and prints the functions with the most
/// exclusive and inclusive samples. The app must run with the VM service on [port] (tools/perf/profile.ps1).
/// Usage: dart run bin/cpu_profile.dart PORT START_S LENGTH_S [TOP]
import 'dart:async';
import 'dart:io';

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

Future<void> main(List<String> args) async {
  final port = int.parse(args[0]);
  final startS = int.parse(args[1]);
  final lengthS = int.parse(args[2]);
  final top = args.length > 3 ? int.parse(args[3]) : 40;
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
  await vm.setFlag('profiler', 'true');
  await vm.setFlag('profile_period', '250');
  final info = await vm.getVM();
  final main = info.isolates!.firstWhere((i) => i.name == 'main', orElse: () => info.isolates!.first);
  await Future<void>.delayed(Duration(seconds: startS));
  final t0 = (await vm.getVMTimelineMicros()).timestamp!;
  await vm.clearCpuSamples(main.id!);
  await Future<void>.delayed(Duration(seconds: lengthS));
  final t1 = (await vm.getVMTimelineMicros()).timestamp!;
  final s = await vm.getCpuSamples(main.id!, t0, t1 - t0);
  final fns = s.functions!;
  final excl = <int, int>{};
  final incl = <int, int>{};
  for (final x in s.samples!) {
    final st = x.stack!;
    if (st.isEmpty) continue;
    excl[st.first] = (excl[st.first] ?? 0) + 1;
    for (final f in st.toSet()) {
      incl[f] = (incl[f] ?? 0) + 1;
    }
  }
  String name(int i) {
    final f = fns[i].function;
    if (f is FuncRef) {
      final owner = f.owner;
      final o = owner is ClassRef ? '${owner.name}.' : (owner is FuncRef ? '${owner.name}.' : '');
      final lib = f.location?.script?.uri ?? '';
      return '$o${f.name}  ${lib.split('/').skip(lib.split('/').length > 2 ? lib.split('/').length - 2 : 0).join('/')}';
    }
    if (f is NativeFunction) return 'native ${f.name}';
    return '$f';
  }
  final n = s.samples!.length;
  stdout.writeln('samples $n over ${lengthS}s (period ${s.samplePeriod} us)');
  stdout.writeln('-- exclusive');
  for (final e in (excl.entries.toList()..sort((a, b) => b.value - a.value)).take(top)) {
    stdout.writeln('${(100 * e.value / n).toStringAsFixed(1).padLeft(5)} %  ${name(e.key)}');
  }
  stdout.writeln('-- inclusive');
  for (final e in (incl.entries.toList()..sort((a, b) => b.value - a.value)).take(top)) {
    stdout.writeln('${(100 * e.value / n).toStringAsFixed(1).padLeft(5)} %  ${name(e.key)}');
  }
  await vm.dispose();
}
