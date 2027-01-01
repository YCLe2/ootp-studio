# The app's files but for its entry point; read by its build and its test.
studio_c=(src/studio/shared/connection/{readonly,client,league}.c
    src/studio/shared/snapshot/{team_view,stats_view}.c
    src/studio/assistant/players/compare.c src/evaluation/grades.c src/studio/ui/bridge.c)
studio_swift=(src/studio/ui/{StudioWindow,TeamReader,GameModel}.swift
    src/studio/ui/compare/{GameReader,CompareModel,Messages,CompareTable,CompareScreen,CompareResult}.swift
    src/studio/ui/edit/{FieldCatalog,SplitAbility,LeagueScale,MockLeague,EditModel,MockPlayers,EditScreen,LeagueStrip,SplitSection,FieldReader,FieldModel,FieldScreen}.swift)
