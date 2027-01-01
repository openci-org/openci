FROM dart:3.14.5 AS build
WORKDIR /src

# Resolve the Dart-only subset of the monorepo, retaining locked versions.
COPY <<EOF pubspec.yaml
name: genuineci_planner_build
publish_to: none
environment:
  sdk: ^3.12.0
workspace:
  - supabase/planner
  - packages/openci_workflow
EOF
COPY pubspec.lock .
COPY supabase/planner/pubspec.yaml supabase/planner/
COPY packages/openci_workflow/pubspec.yaml packages/openci_workflow/
RUN dart pub get

COPY supabase/planner/lib supabase/planner/lib
COPY supabase/planner/bin/planner.dart supabase/planner/bin/
COPY packages/openci_workflow/lib packages/openci_workflow/lib
RUN dart compile exe supabase/planner/bin/planner.dart -o /planner

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /planner /planner
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/planner"]
