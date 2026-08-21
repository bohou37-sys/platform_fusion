function threatRanking = updateThreatRanking(varargin)
% updateThreatRanking
% Maintain per-batch threat ranking with stale-row deletion.
%
% Row fields:
%   batch, time, F_vector, threatLevel, rank

    persistent threatMatrix latestTime

    if nargin == 1 && isResetCommand(varargin{1})
        threatMatrix = emptyThreatRow();
        latestTime = [];
        threatRanking = threatMatrix;
        return;
    end

    if nargin ~= 5
        error('updateThreatRanking requires batch, time, F_vector, threatLevel and MaxThreatAge.');
    end

    batchId = varargin{1};
    currentTime = varargin{2};
    F_vector = varargin{3};
    threatLevel = varargin{4};
    MaxThreatAge = varargin{5};

    if isempty(threatMatrix)
        threatMatrix = emptyThreatRow();
    end

    if ~isempty(currentTime)
        if isempty(latestTime)
            latestTime = currentTime;
        else
            latestTime = max(latestTime, currentTime);
        end

        threatMatrix = removeStaleRows(threatMatrix, latestTime, MaxThreatAge);
    end

    if isempty(batchId) || isempty(F_vector)
        threatRanking = assignThreatRanks(threatMatrix);
        return;
    end

    batchIdx = find([threatMatrix.batch] == batchId, 1);

    if isempty(batchIdx)
        threatMatrix(end + 1, 1) = makeThreatRow(batchId, currentTime, F_vector, threatLevel); %#ok<AGROW>
    else
        threatMatrix(batchIdx).time = currentTime;
        threatMatrix(batchIdx).F_vector = F_vector(:)';
        threatMatrix(batchIdx).threatLevel = threatLevel;
    end

    threatMatrix = assignThreatRanks(threatMatrix);
    threatRanking = threatMatrix;
end

function tf = isResetCommand(value)
    tf = (ischar(value) && strcmpi(value, 'reset')) || ...
        (isstring(value) && isscalar(value) && strcmpi(char(value), 'reset'));
end

function rows = emptyThreatRow()
    rows = repmat(struct( ...
        'batch', [], ...
        'time', [], ...
        'F_vector', [], ...
        'threatLevel', '', ...
        'rank', []), 0, 1);
end

function row = makeThreatRow(batchId, currentTime, F_vector, threatLevel)
    row = struct();
    row.batch = batchId;
    row.time = currentTime;
    row.F_vector = F_vector(:)';
    row.threatLevel = threatLevel;
    row.rank = [];
end

function rows = removeStaleRows(rows, currentTime, maxAge)
    if isempty(rows) || isempty(currentTime)
        return;
    end

    keepMask = true(numel(rows), 1);

    for i = 1:numel(rows)
        if ~isempty(rows(i).time) && currentTime - rows(i).time > maxAge
            keepMask(i) = false;
        end
    end

    rows = rows(keepMask);
end

function rows = assignThreatRanks(rows)
    if isempty(rows)
        return;
    end

    maxLen = max(arrayfun(@(row) numel(row.F_vector), rows));
    scoreMatrix = zeros(numel(rows), maxLen);

    for i = 1:numel(rows)
        len = numel(rows(i).F_vector);
        if len > 0
            scoreMatrix(i, 1:len) = rows(i).F_vector;
        end
    end

    sortColumns = -1:-1:-maxLen;
    [~, order] = sortrows(scoreMatrix, sortColumns);
    rows = rows(order);

    for i = 1:numel(rows)
        rows(i).rank = i;
    end
end
