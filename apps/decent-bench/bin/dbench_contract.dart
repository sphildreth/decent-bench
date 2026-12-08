import 'dart:io';

import 'package:decent_bench/app/headless_contract_runner.dart';

Future<void> main(List<String> args) async {
  final parsed = parseHeadlessContractCliArguments(args);

  final helpText = parsed.helpText;
  if (helpText != null) {
    stdout.writeln(helpText);
    return;
  }
  final errorMessage = parsed.errorMessage;
  if (errorMessage != null) {
    stderr.writeln(errorMessage);
    exit(2);
  }

  exit(await runHeadlessContractCli(parsed.options!));
}
