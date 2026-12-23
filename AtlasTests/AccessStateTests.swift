import Testing
@testable import Atlas

struct AccessStateTests {
    @Test func validationAndReset() {
        var form = AccessState()
        form.email = "  \n"
        #expect(!form.canReset)
        form.email = "  me@example.org\n"
        #expect(form.address == "me@example.org")
        #expect(form.canReset)
        form.password = "12345"
        #expect(!form.canSubmit)
        form.password += "6"
        #expect(form.canSubmit)
        let resetStarted = form.begin(.reset)
        #expect(resetStarted)
        let signInDuringReset = form.begin(.signIn)
        #expect(!signInDuringReset)
        let secondReset = form.begin(.reset)
        #expect(!secondReset)
        form.finish()
        #expect(form.canSubmit)
    }

    @Test func submissionGuard() {
        var form = AccessState()
        form.email = "me@example.org"
        form.password = "a b c "
        let wrongModeCreate = form.begin(.create)
        #expect(!wrongModeCreate)
        form.toggleMode()
        let wrongModeSignIn = form.begin(.signIn)
        #expect(!wrongModeSignIn)
        let creationStarted = form.begin(.create)
        #expect(creationStarted)
        form.toggleMode()
        #expect(form.mode == .create)
        form.finish()
        form.toggleMode()
        let signInAfterRetry = form.begin(.signIn)
        #expect(signInAfterRetry)
        #expect(form.password == "a b c ")
    }

    @Test func confirmationAndFocus() {
        var form = AccessState()
        #expect(form.nextField(after: .email, recovering: false) == .password)
        #expect(form.nextField(after: .password, recovering: false) == nil)
        #expect(form.nextField(after: .password, recovering: true) == .confirmation)
        #expect(form.nextField(after: .confirmation, recovering: true) == nil)
        form.password = "123456"
        form.confirmation = "12345"
        let mismatch = form.begin(.updatePassword)
        #expect(!mismatch)
        form.confirmation = form.password
        let confirmed = form.begin(.updatePassword)
        #expect(confirmed)
        #expect(!form.canRecover)
    }
}
