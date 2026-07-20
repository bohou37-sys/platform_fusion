function assignment = global_assignment_simple(costMatrix, missPenalty)
%GLOBAL_ASSIGNMENT_SIMPLE 使用独立漏配列求解矩形分配问题。
targetNumber = size(costMatrix, 1);
localNumber = size(costMatrix, 2);
assignment = zeros(targetNumber, 1);
if targetNumber == 0 || localNumber == 0
    return;
end

augmentedCost = [costMatrix, missPenalty * ones(targetNumber, targetNumber)];
largeCost = max(1e6, missPenalty * 1e4);
augmentedCost(~isfinite(augmentedCost)) = largeCost;
[rowAssignment, ~] = rectangular_hungarian(augmentedCost);

for targetIndex = 1:targetNumber
    selectedColumn = rowAssignment(targetIndex);
    if selectedColumn >= 1 && selectedColumn <= localNumber && ...
            isfinite(costMatrix(targetIndex, selectedColumn)) && ...
            costMatrix(targetIndex, selectedColumn) < missPenalty
        assignment(targetIndex) = selectedColumn;
    end
end
end

function [rowAssignment, totalCost] = rectangular_hungarian(costMatrix)
%RECTANGULAR_HUNGARIAN 使用最短增广路求解列数不少于行数的矩形分配。
[rowNumber, columnNumber] = size(costMatrix);
if columnNumber < rowNumber
    error('global_assignment_simple:InvalidSize', ...
        'Column count must be at least row count.');
end

u = zeros(rowNumber + 1, 1);
v = zeros(columnNumber + 1, 1);
p = zeros(columnNumber + 1, 1);
way = zeros(columnNumber + 1, 1);

for rowIndex = 1:rowNumber
    p(1) = rowIndex;
    j0 = 1;
    minValue = inf(columnNumber + 1, 1);
    used = false(columnNumber + 1, 1);
    while true
        used(j0) = true;
        i0 = p(j0);
        delta = inf;
        j1 = 0;
        for columnIndex = 2:columnNumber + 1
            if ~used(columnIndex)
                current = costMatrix(i0, columnIndex - 1) - ...
                    u(i0 + 1) - v(columnIndex);
                if current < minValue(columnIndex)
                    minValue(columnIndex) = current;
                    way(columnIndex) = j0;
                end
                if minValue(columnIndex) < delta
                    delta = minValue(columnIndex);
                    j1 = columnIndex;
                end
            end
        end
        for columnIndex = 1:columnNumber + 1
            if used(columnIndex)
                u(p(columnIndex) + 1) = u(p(columnIndex) + 1) + delta;
                v(columnIndex) = v(columnIndex) - delta;
            else
                minValue(columnIndex) = minValue(columnIndex) - delta;
            end
        end
        j0 = j1;
        if p(j0) == 0
            break;
        end
    end

    while true
        j1 = way(j0);
        p(j0) = p(j1);
        j0 = j1;
        if j0 == 1
            break;
        end
    end
end

rowAssignment = zeros(rowNumber, 1);
for columnIndex = 2:columnNumber + 1
    if p(columnIndex) > 0
        rowAssignment(p(columnIndex)) = columnIndex - 1;
    end
end
linearIndex = sub2ind(size(costMatrix), (1:rowNumber)', rowAssignment);
totalCost = sum(costMatrix(linearIndex));
end
