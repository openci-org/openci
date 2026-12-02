/// Select a worker by passing a preset to the workflow's `machine` argument.
enum MachineType {
  macOsLatest('macos-latest'),

  /// A Linux VM with 2 vCPUs and 8 GiB of RAM.
  linuxMedium('linux-medium');

  const MachineType(this.runsOn);
  final String runsOn;
}
