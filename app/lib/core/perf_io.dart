import 'dart:io';

int? memoryMb() => (ProcessInfo.currentRss / 1048576).round();
int? processors() => Platform.numberOfProcessors;
String platformName() => '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
