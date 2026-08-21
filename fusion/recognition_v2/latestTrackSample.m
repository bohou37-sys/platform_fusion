function latestTrack = latestTrackSample(trackHistory)
% latestTrackSample
% Extract the latest scalar motion values from a FusionTrack track history.

    if isempty(trackHistory)
        latestTrack = [];
        return;
    end

    latestTrack = struct();
    fields = fieldnames(trackHistory);

    for i = 1:numel(fields)
        fieldName = fields{i};
        value = trackHistory.(fieldName);

        if isempty(value)
            latestTrack.(fieldName) = [];
        else
            latestTrack.(fieldName) = value(end);
        end
    end
end
