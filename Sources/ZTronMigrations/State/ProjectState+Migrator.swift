extension ProjectState {
    // Django: django.db.migrations.state.ProjectState.from_apps
    /// The state a migrator's declarations describe: the models, triggers and views of every
    /// registered app, in registration order. It is what the autodetector compares the migrations with.
    package init(migrator: Migrator) {
        self.init(models: migrator.apps.flatMap(\.models))
        triggers = migrator.apps.flatMap(\.triggers)
        views = migrator.apps.flatMap(\.views)
    }
}
