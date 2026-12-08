import SwiftUI

struct HistoryView: View {
    @ObservedObject var workspace: Workspace
    let status: ProjectStatus

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: headerIcon)
                            .font(.title2)
                            .foregroundStyle(headerTint)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Cryptographic Event Chain")
                                .font(.headline)
                            Text("Every task lease, message, decision, and approval is Ed25519-signed and hash-chained in your project authority.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            Task { await workspace.verify() }
                        } label: {
                            Label("Verify Signed History", systemImage: "checkmark.shield")
                        }
                        .outbuildGlassButton(prominent: true)
                        .disabled(workspace.busy)
                    }

                    Divider().overlay(OutBuildTheme.hairline)

                    HStack(spacing: 24) {
                        statBlock(label: "Authority Mode", value: status.integrity.connectivity)
                        statBlock(label: "Events in View", value: "\(status.integrity.event_count)")
                        statBlock(
                            label: "Chain Integrity",
                            value: status.integrity.verified ? "VERIFIED" : "ATTENTION"
                        )
                    }
                }
                .outbuildCard(padding: 18)

                if let result = workspace.verification {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("LAST VERIFICATION RECEIPT")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .tracking(1.1)
                                .foregroundStyle(.secondary)
                            Spacer()
                            StatusPill(
                                label: result.verified ? "VERIFIED" : "MISMATCH",
                                icon: result.verified ? "checkmark.seal.fill" : "xmark.octagon.fill",
                                tint: result.verified ? OutBuildTheme.verified : OutBuildTheme.halted
                            )
                        }

                        Text(result.verified
                             ? "Verified all \(result.events) signed events from genesis to head with zero hash or signature discrepancies."
                             : "Signed history verification failed. Inspect with `outbuild verify` before continuing.")
                            .font(.callout)
                            .foregroundStyle(result.verified ? Color.primary : OutBuildTheme.halted)

                        MonospaceCopyRow(
                            title: "Verified Head Digest",
                            value: result.head,
                            onCopy: workspace.copyToClipboard
                        )
                    }
                    .outbuildCard(padding: 18)
                }
            }
            .padding(24)
        }
        .background(OutBuildTheme.canvas)
        .outbuildScrollEdge()
    }

    private var headerIcon: String {
        if let result = workspace.verification {
            return result.verified ? "checkmark.seal.fill" : "xmark.octagon.fill"
        }
        return status.integrity.verified ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
    }

    private var headerTint: Color {
        if let result = workspace.verification {
            return result.verified ? OutBuildTheme.verified : OutBuildTheme.halted
        }
        return status.integrity.verified ? OutBuildTheme.verified : OutBuildTheme.caution
    }

    private func statBlock(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.callout, design: .monospaced).weight(.semibold))
                .monospacedDigit()
        }
    }
}
