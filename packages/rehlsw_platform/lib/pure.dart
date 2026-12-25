/// The half of the platform core that also builds for the web: no dart:io and no dart:ffi behind it.
library;

export 'src/common/clock.dart';
export 'src/common/crypto.dart';
export 'src/common/env_var.dart';
export 'src/common/errors.dart';
export 'src/common/fs.dart';
export 'src/common/json_bounded.dart';
export 'src/common/net.dart';
export 'src/common/text.dart';
export 'src/common/timers.dart';
export 'src/common/versions.dart';
export 'src/security/deep_link.dart';
export 'src/security/paths.dart';
export 'src/settings/data_folder.dart';
export 'src/settings/keys.dart';
export 'src/settings/languages.dart';
export 'src/settings/settings.dart';
export 'src/settings/skins.dart';
export 'src/settings/text_size.dart';
export 'src/updates/flow.dart';
export 'src/updates/update_list.dart';
