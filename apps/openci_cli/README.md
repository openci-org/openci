# OpenCI CLI

Use the `openci` command to authenticate with OpenCI, manage teams and secrets,
and configure App Store Connect for your workflows.

Install the CLI with Dart:

```sh
dart pub global activate openci_cli_plus
```

Run `openci --help` to list the available commands. Use
`openci <command> --help` for command-specific options.

Create a `genuineci/` directory at the project root for your Dart workflows.
`openci sync` writes generated files to `genuineci/generated/`. It uses
`openci/generated/` only if the project has no `genuineci/` directory.

See the [OpenCI documentation](https://openci.org/en/docs/cli/) for more details.
