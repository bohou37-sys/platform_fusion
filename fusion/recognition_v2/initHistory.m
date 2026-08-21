function historyData = initHistory(MaxBatch, MaxHistory)
% initHistory
% Initialize an empty bounded history cache.

    historyData = struct();
    historyData.MaxBatch = MaxBatch;
    historyData.MaxHistory = MaxHistory;
    historyData.updateCounter = 0;
    historyData.batches = repmat(emptyBatch(), 0, 1);
end

function batch = emptyBatch()
    batch = struct();
    batch.batch = [];
    batch.lastUpdated = [];
    batch.sensors = struct();
end
