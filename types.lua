--- @meta _

---  11.1 will likely allow adding applicationPeakTime, applicationEncounterAvg, applicationRecentMs
--- @class NAP_ElementData
--- @field addonName string
--- @field addonTitle string
--- @field addonNotes string
--- @field addonIcon string
--- @field memoryUsage number
--- @field peakTime number
--- @field overallPeakTime number
--- @field encounterAvg number
--- @field overallEncounterAvg number
--- @field recentMs number
--- @field overallRecentMs number
--- @field averageMs number
--- @field totalMs number
--- @field overallTotalMs number
--- @field applicationTotalMs number
--- @field numberOfTicks number
--- @field over1Ms number
--- @field over5Ms number
--- @field over10Ms number
--- @field over50Ms number
--- @field over100Ms number
--- @field over500Ms number
--- @field over1000Ms number
--- @field overMsSum number

--- @class NAP_AddonInfo
--- @field title string
--- @field notes string
--- @field iconMarkup string

--- @class NAP_Bucket
--- @field tickMap table<number, number> # tickIndex -> timestamp
--- @field lastTick table<string, table<number, number>> # addonName -> {tickIndex -> ms}
--- @field curTickIndex number

--- @class NAP_PartialSnapshot
--- @field isComplete false # false until the snapshot is completed
--- @field startMetrics table<string, table<number, number>> # addonName -> {ms -> numberOfMsSpikes}
--- @field startTick number # 0 if in passive mode
--- @field startTime number
--- @field startTotal table<string, number> # addonName -> ms; empty table if in passive mode
--- @field peakTime table<string, number> # addonName -> ms

--- @class NAP_Snapshot: NAP_PartialSnapshot
--- @field isComplete true
--- @field endMetrics table<string, table<number, number>> # addonName -> {ms -> numberOfMsSpikes}
--- @field endTick number # 0 if in passive mode
--- @field endTime number
--- @field startTotal nil
--- @field total nil|table<string, number> # addonName -> ms; nil if in passive mode
--- @field bossAvg table<string, number> # addonName -> ms
--- @field recentAvg table<string, number> # addonName -> ms
--- @field peakTime table<string, number> # addonName -> ms

--- @class NAP_SnapshotCollection
--- @field snapshot NAP_Snapshot|NAP_PartialSnapshot

--- @class NAP_CombatSnapshot: NAP_SnapshotCollection

--- @class NAP_PersistableSnapshotCollection: NAP_SnapshotCollection
--- @field isCurrentSession boolean

--- @class NAP_ChallengeModeSnapshot: NAP_PersistableSnapshotCollection
--- @field mapID number
--- @field mapName string
--- @field level number
--- @field completed boolean

--- @class NAP_EncounterSnapshot: NAP_PersistableSnapshotCollection
--- @field encounterID number
--- @field name string # encounter name
--- @field kill boolean

--- @class NAP_ColumnInfo.Column
--- @field ID NAP_HeaderID
--- @field order number
--- @field availableInPassiveMode boolean? # defaults to false
--- @field justifyLeft boolean? # defaults to false
--- @field title string
--- @field width number
--- @field textFormatter (fun(number): string)|(fun(string): string)
--- @field textFunc nil|fun(NAP_ElementData): string|number # either textKey or textFunc must be defined
--- @field textKey nil|string # either textKey or textFunc must be defined
--- @field tooltip nil|string
--- @field sortMethods {[-1]: fun(NAP_ElementData, NAP_ElementData): boolean, [1]: fun(NAP_ElementData, NAP_ElementData): boolean}

--- Per-bin sums of the frame data of a time range, used by the graph window
--- @class NAP_GraphBins
--- @field binSeconds number
--- @field numBins number? # live bins only
--- @field origin number # timestamp of bin 0
--- @field minTimestamp number # frames before this are skipped
--- @field maxTimestamp number # frames after this are skipped
--- @field firstBin number? # snapshot bins only
--- @field lastBin number? # snapshot bins only; later frames are added to this bin
--- @field frames table<number, number> # bin -> number of frames
--- @field frameTime table<number, number> # bin -> seconds between consecutive frames
--- @field intervals table<number, number> # bin -> number of intervals in frameTime
--- @field maxInterval table<number, number> # bin -> seconds of the slowest frame
--- @field sum table<string, table<number, number>> # addonName -> {bin -> ms}
--- @field peak table<string, table<number, number>> # addonName -> {bin -> ms}
--- @field lastTimestamp number? # timestamp of the last counted frame
--- @field isPending boolean? # snapshot bins that are still being built
--- @field excludedKey string? # snapshot bins only; the excluded addons when they were built
--- @field buckets NAP_Bucket[]? # live bins only; the buckets table they were built from
--- @field bucket NAP_Bucket? # live bins only; the last bucket that was processed
--- @field tickIndex number? # live bins only; the last tick that was processed in that bucket
--- @field prunedUntil number? # live bins only

--- @class NAP_GraphSeries
--- @field key string # addonName, or a special key for the total or the framerate
--- @field title string
--- @field color number[]
--- @field values table<number, number> # bin -> value; nil for bins without frames
--- @field scale number? # temporary: plain FPS values are scaled onto the ms axis

--- What the graph window currently shows, for the hover tooltip
--- @class NAP_GraphRendered
--- @field series NAP_GraphSeries[]
--- @field bins NAP_GraphBins
--- @field firstBin number
--- @field lastBin number
--- @field xOfBin fun(bin: number): number
--- @field xMin number
--- @field xMax number
--- @field timeText fun(bin: number): string
--- @field budgetText string? # the frame budget or FPS target line
--- @field note string?
