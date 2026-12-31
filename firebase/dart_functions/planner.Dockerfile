FROM dart:3.14.5 AS build
WORKDIR /src

# Resolve the Dart-only subset of the monorepo, retaining locked versions.
COPY <<EOF pubspec.yaml
name: genuineci_planner
publish_to: none
environment:
  sdk: ^3.12.0
workspace:
  - firebase/dart_functions
  - packages/openci_shared
  - packages/openci_workflow
EOF
COPY pubspec.lock .
COPY firebase/dart_functions/pubspec.yaml firebase/dart_functions/
COPY packages/openci_shared/pubspec.yaml packages/openci_shared/
COPY packages/openci_workflow/pubspec.yaml packages/openci_workflow/
RUN dart pub get

COPY firebase/dart_functions/lib firebase/dart_functions/lib
COPY firebase/dart_functions/bin/planner.dart firebase/dart_functions/bin/
COPY packages/openci_shared/lib packages/openci_shared/lib
COPY packages/openci_workflow/lib packages/openci_workflow/lib
RUN dart compile exe firebase/dart_functions/bin/planner.dart -o /planner

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /planner /planner
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/planner"]
