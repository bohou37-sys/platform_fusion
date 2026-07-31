function [localTrackBank, measurements] = ...
    update_platform_local_track_bank(localTrackBank, measurements, ...
    currentTime, config)
%UPDATE_PLATFORM_LOCAL_TRACK_BANK 按传感器和本地批号追加最新上报点。
if nargin < 1 || isempty(localTrackBank)
    localTrackBank = repmat(platform_local_track_template(), 0, 1);
end
if isempty(measurements)
    localTrackBank = prune_stale_entries(localTrackBank, currentTime, config);
    return;
end

associationWindowSecond = config_vector(config, ...
    'associationWindowSecondBySensor', 3 * ones(1, 6));
maximumGap = config_vector(config, ...
    'maximumPointGapSecond', [0.5, 0.5, 3, 3, 3, 3]);

for measurementIndex = 1:numel(measurements)
    measurement = measurements(measurementIndex);
    sensorId = measurement.sensorId;
    localTrackId = measurement.trackId;
    if ~valid_local_track_key(sensorId, localTrackId, numel(maximumGap))
        continue;
    end
    entryIndex = find_entry(localTrackBank, sensorId, localTrackId);
    if entryIndex == 0
        entry = platform_local_track_template();
        entry.sensorId = sensorId;
        entry.localTrackId = localTrackId;
        entry.kind = measurement.kind;
        localTrackBank(end + 1, 1) = entry; %#ok<AGROW>
        entryIndex = numel(localTrackBank);
    end

    entry = localTrackBank(entryIndex);
    incompatibleKind = ~isempty(entry.kind) && ...
        ~strcmp(entry.kind, measurement.kind);
    excessiveGap = isfinite(entry.lastTime) && ...
        measurement.time - entry.lastTime > maximumGap(sensorId) + 1e-9;
    timeRollback = isfinite(entry.lastTime) && ...
        measurement.time < entry.lastTime - 1e-9;
    if incompatibleKind || excessiveGap || timeRollback
        entry = reset_entry(entry, measurement);
    end

    duplicateIndex = zeros(1, 0);
    if ~isempty(entry.points)
        duplicateIndex = find(abs([entry.points.time] - ...
            measurement.time) <= 1e-9, 1, 'last');
    end
    if isempty(duplicateIndex)
        entry.points(end + 1, 1) = measurement;
        entry.totalPointCount = entry.totalPointCount + 1;
    else
        entry.points(duplicateIndex) = measurement;
    end
    if ~isfinite(entry.firstTime)
        entry.firstTime = measurement.time;
    end
    entry.lastTime = measurement.time;
    entry.kind = measurement.kind;
    windowStartTime = measurement.time - ...
        associationWindowSecond(sensorId);
    keepPoint = [entry.points.time] >= windowStartTime - 1e-9 & ...
        [entry.points.time] <= measurement.time + 1e-9;
    entry.points = entry.points(keepPoint);
    localTrackBank(entryIndex) = entry;
    measurements(measurementIndex).localTrackPointCount = ...
        entry.totalPointCount;
    measurements(measurementIndex).localTrackWindowPointCount = ...
        numel(entry.points);
end
localTrackBank = prune_stale_entries(localTrackBank, currentTime, config);
end

function entry = reset_entry(entry, measurement)
sensorId = entry.sensorId;
localTrackId = entry.localTrackId;
entry = platform_local_track_template();
entry.sensorId = sensorId;
entry.localTrackId = localTrackId;
entry.kind = measurement.kind;
end

function bank = prune_stale_entries(bank, currentTime, config)
if isempty(bank)
    return;
end
maximumGap = config_vector(config, ...
    'maximumPointGapSecond', [0.5, 0.5, 3, 3, 3, 3]);
keep = true(1, numel(bank));
for index = 1:numel(bank)
    sensorId = bank(index).sensorId;
    if sensorId < 1 || sensorId > numel(maximumGap) || ...
            ~isfinite(bank(index).lastTime)
        keep(index) = false;
        continue;
    end
    keep(index) = currentTime - bank(index).lastTime <= ...
        3 * maximumGap(sensorId) + 1e-9;
end
bank = bank(keep);
end

function index = find_entry(bank, sensorId, localTrackId)
index = 0;
if isempty(bank)
    return;
end
candidate = find([bank.sensorId] == sensorId & ...
    [bank.localTrackId] == localTrackId, 1, 'first');
if ~isempty(candidate)
    index = candidate;
end
end

function tf = valid_local_track_key(sensorId, localTrackId, sensorNumber)
tf = isnumeric(sensorId) && isscalar(sensorId) && isfinite(sensorId) && ...
    sensorId >= 1 && sensorId <= sensorNumber && sensorId == round(sensorId) && ...
    isnumeric(localTrackId) && isscalar(localTrackId) && ...
    isfinite(localTrackId) && localTrackId > 0 && ...
    localTrackId == round(localTrackId);
end

function value = config_vector(config, fieldName, defaultValue)
value = defaultValue;
if isstruct(config) && isfield(config, fieldName) && ...
        isnumeric(config.(fieldName)) && ...
        numel(config.(fieldName)) == numel(defaultValue) && ...
        all(isfinite(config.(fieldName)(:)))
    value = double(config.(fieldName)(:))';
end
end
