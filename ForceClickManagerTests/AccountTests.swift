import XCTest

final class AccountTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loc.override = "ru"
    }

    override func tearDown() {
        Loc.override = nil
        super.tearDown()
    }

    func testPKCEChallengeMatchesRFC7636() {
        XCTAssertEqual(PKCE.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let v = PKCE.verifier()
        XCTAssertEqual(v.count, 43)
        XCTAssertNil(v.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")))
        XCTAssertNotEqual(v, PKCE.verifier())
    }

    func testPlanLimitsMatchServer() {
        XCTAssertEqual(CloudPlan.guest.defaultLimits, CloudPlan.Limits(ai: 35, currency: 5))
        XCTAssertEqual(CloudPlan.free.defaultLimits, CloudPlan.Limits(ai: 50, currency: 15))
        XCTAssertEqual(CloudPlan.pro.defaultLimits.ai, 500)
        XCTAssertEqual(CloudPlan.limitText(9999), "без лимита")
        XCTAssertEqual(CloudPlan.limitText(50), "50")
        XCTAssertTrue(CloudPlan.owner.isPro)
        XCTAssertFalse(CloudPlan.free.isPro)
    }

    func testUpsellTexts() {
        XCTAssertEqual(CloudUpsell.answers(limit: 35, plan: .guest), "35 ответов на сегодня закончились. Войдите — будет 50 в день.")
        XCTAssertEqual(CloudUpsell.answers(limit: 50, plan: .free), "50 ответов на сегодня закончились. С Pro — без лимита.")
        XCTAssertEqual(CloudUpsell.currency(limit: 5, plan: .guest), "Пересчёт валют: 5 в день без входа. Войдите — будет 15.")
        XCTAssertEqual(CloudUpsell.currency(limit: 15, plan: .free), "Пересчёт валют: 15 в день. С Pro — без лимита.")
        XCTAssertEqual(AnswerError.cloudDailyLimit(35, .guest).errorDescription, CloudUpsell.answers(limit: 35, plan: .guest))
        XCTAssertFalse(AnswerError.cloudProRequired.canRetry)
        Loc.override = "en"
        XCTAssertEqual(CloudUpsell.answers(limit: 35, plan: .guest), "You've used today's 35 answers. Sign in to get 50 a day.")
    }

    func testCloudUnreachableExplainsVPNForRussianUsers() {
        Loc.override = "ru"
        XCTAssertTrue(CloudAPI.showsRussiaVPNHint)
        XCTAssertTrue(AnswerError.cloudUnreachable.errorDescription!.contains("VPN"))
        XCTAssertTrue(AnswerError.cloudUnreachable.canRetry)
    }

    @MainActor
    func testApplyMeParsesPlanLimitsAndUsage() {
        let a = CloudAccount.shared
        a.apply(me: [
            "plan": "pro", "signedIn": true, "email": "ann@example.com", "name": "Ann",
            "proUntil": "2027-01-13T12:00:00.000Z",
            "limits": ["ai": 500, "currency": 9999], "used": ["ai": 3, "currency": 1],
            "providers": ["google": true, "yandex": false],
            "prices": ["monthly": "149 ₽", "yearly": "1 190 ₽", "available": true],
            "subscription": ["plan": "month", "nextChargeAt": "2027-01-13T00:00:00.000Z"],
            "proPage": "https://force-click-cloud.deazout.workers.dev/pro",
            "cabinet": "https://force-click-cloud.deazout.workers.dev/account",
        ])
        XCTAssertEqual(a.plan, .pro)
        XCTAssertEqual(a.displayName, "Ann")
        XCTAssertEqual(a.limits, CloudPlan.Limits(ai: 500, currency: 9999))
        XCTAssertEqual(a.used, CloudPlan.Limits(ai: 3, currency: 1))
        XCTAssertEqual(a.providers, [.google])
        XCTAssertNotNil(a.proUntil)
        XCTAssertTrue(a.paymentsAvailable)
        XCTAssertNotNil(a.nextCharge)
        XCTAssertEqual(a.prices.monthly, "149 ₽")
        XCTAssertEqual(a.proPageURL.path, "/pro")
        a.noteAnswer(plan: .pro, remaining: 490, limit: 500)
        XCTAssertEqual(a.used.ai, 10)
        // Сервер не знает сессию — снова гость, без ошибок.
        a.apply(me: ["plan": "guest", "signedIn": false, "limits": ["ai": 35, "currency": 5]])
        XCTAssertEqual(a.plan, .guest)
        XCTAssertFalse(a.signedIn)
        XCTAssertNil(a.email)
    }

    @MainActor
    func testAuthURLWithoutPendingSignInIsRejectedGracefully() {
        let a = CloudAccount.shared
        XCTAssertFalse(a.handle(url: URL(string: "https://example.com/auth?code=x")!))
        XCTAssertTrue(a.handle(url: URL(string: "forceclickmanager://auth?code=abc")!))
        XCTAssertEqual(a.errorText, "Не удалось войти. Попробуйте ещё раз.")
    }
}
