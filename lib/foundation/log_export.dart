/// One-tap diagnostic log export to a shareable TXT file.
library;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import 'log.dart';
import 'share_helper.dart';

/// Export all persisted logs as a `.txt` file and open the system share sheet.
///
/// Returns `true` when a file was produced and handed to the share sheet,
/// `false` when there is nothing to export. Throws on I/O or share failures.
Future<bool> exportJoyComicLogsTxt({
  BuildContext? context,
  String? note,
  Rect? sharePositionOrigin,
}) async {
  final origin = sharePositionOrigin ?? safeSharePositionOrigin(context);
  final file = await Log.writeExportTxtFile(note: note);
  if (file == null) return false;

  final fileName = p.basename(file.path);

  await Share.shareXFiles(
    [XFile(file.path, mimeType: 'text/plain', name: fileName)],
    subject: 'Joy Comic 诊断日志',
    text: 'Joy Comic 诊断日志（TXT）',
    sharePositionOrigin: origin,
    fileNameOverrides: [fileName],
  );
  return true;
}
