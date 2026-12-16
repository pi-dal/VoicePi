import Foundation

struct ACPSessionConfigSelectOption: Decodable, Equatable, Sendable {
    let value: String
    let name: String?
    let description: String?

    init(value: String, name: String? = nil, description: String? = nil) {
        self.value = value
        self.name = name
        self.description = description
    }
}

private struct ACPSessionConfigOptionGroup: Decodable {
    let options: [ACPSessionConfigSelectOption]
}

struct ACPSessionConfigOption: Decodable, Equatable, Sendable {
    let id: String
    let name: String?
    let category: String?
    let type: String?
    let currentValue: String?
    let options: [ACPSessionConfigSelectOption]

    init(
        id: String,
        name: String? = nil,
        category: String? = nil,
        type: String? = nil,
        currentValue: String? = nil,
        options: [ACPSessionConfigSelectOption] = []
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.type = type
        self.currentValue = currentValue
        self.options = options
    }

    var availableValues: [String] {
        var seen = Set<String>()
        var values: [String] = []
        values.reserveCapacity(options.count)
        for option in options {
            let trimmed = option.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            values.append(trimmed)
        }
        return values
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, category, type, currentValue, options
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.name = try container.decodeIfPresent(String.self, forKey: .name)
        self.category = try container.decodeIfPresent(String.self, forKey: .category)
        self.type = try container.decodeIfPresent(String.self, forKey: .type)
        self.currentValue = try container.decodeIfPresent(String.self, forKey: .currentValue)

        if let ungrouped = try? container.decode([ACPSessionConfigSelectOption].self, forKey: .options) {
            self.options = ungrouped
        } else if let grouped = try? container.decode([ACPSessionConfigOptionGroup].self, forKey: .options) {
            self.options = grouped.flatMap(\.options)
        } else {
            self.options = []
        }
    }
}

struct ACPSessionSetConfigOptionParams: Codable, Equatable, Sendable {
    let sessionId: String
    let configId: String
    let value: String
}

struct ACPSessionSetConfigOptionResult: Decodable, Equatable, Sendable {
    let configOptions: [ACPSessionConfigOption]?

    init(configOptions: [ACPSessionConfigOption]? = nil) {
        self.configOptions = configOptions
    }
}

enum ACPSessionModelSelectionPlan: Equatable, Sendable {
    case none
    case alreadySelected
    case setConfigOption(configId: String, value: String)
}

enum ACPSessionModelSelector {
    static func modelOption(in configOptions: [ACPSessionConfigOption]?) -> ACPSessionConfigOption? {
        guard let configOptions else { return nil }
        return configOptions.first { option in
            let normalizedCategory = option.category?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            if normalizedCategory == "model" {
                return true
            }
            return normalizedCategory.isEmpty
                && option.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "model"
        }
    }

    static func planSelection(
        requestedModel: String?,
        configOptions: [ACPSessionConfigOption]?
    ) throws -> ACPSessionModelSelectionPlan {
        let trimmedModel = requestedModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedModel.isEmpty else {
            return .none
        }

        guard let option = modelOption(in: configOptions) else {
            throw ACPWireError.protocolViolation(
                "ACP agent did not advertise a model selector."
            )
        }

        if option.currentValue?.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedModel {
            return .alreadySelected
        }

        let advertisedValues = option.availableValues
        if !advertisedValues.isEmpty && !advertisedValues.contains(trimmedModel) {
            throw ACPWireError.protocolViolation(
                "ACP agent does not offer model '\(trimmedModel)'."
            )
        }

        return .setConfigOption(configId: option.id, value: trimmedModel)
    }

    static func confirmSelection(
        configId: String,
        expectedValue: String,
        response: ACPSessionSetConfigOptionResult
    ) throws {
        guard let returnedOptions = response.configOptions, !returnedOptions.isEmpty else {
            return
        }

        if let matchingOption = returnedOptions.first(where: { $0.id == configId }),
           matchingOption.currentValue?.trimmingCharacters(in: .whitespacesAndNewlines) == expectedValue {
            return
        }

        throw ACPWireError.protocolViolation(
            "ACP agent did not confirm model '\(expectedValue)'."
        )
    }
}
