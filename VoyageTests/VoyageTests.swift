//
//  VoyageTests.swift
//  VoyageTests
//
//  Created by 김봉섭 on 4/6/26.
//

import Testing
@testable import Voyage

struct VoyageTests {

    @Test func agentRecordType_hasExpectedValue() {
        #expect(VoyageAgent.recordType == "Agent")
    }

}
