# The app's files but for its entry point; read by its build and its test. New files of the
# Assistant and the Editor are found in their own folders.
shopt -s nullglob
studio_c=(src/studio/shared/connection/{readonly,client,league}.c
    src/studio/shared/snapshot/{team_view,stats_view}.c
    src/studio/{assistant,editor}/*/*.c src/evaluation/grades.c src/studio/ui/bridge.c)
studio_swift=(src/studio/ui/{StudioWindow,TeamReader,GameModel}.swift src/studio/ui/*/*.swift)
shopt -u nullglob
