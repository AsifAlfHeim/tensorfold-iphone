import SwiftUI

struct AboutView: View {
    let downloads: ModelDownloadCenter
    @Environment(\.dismiss) private var dismiss

    private static let upstreamCommit = "062cc60acd3b6079c9c17ba644f9cf6bb7349fd6"
    private static let upstreamURL = URL(string: "https://github.com/ThinkOffApp/tensorfold-iphone/commit/\(upstreamCommit)")!

    private var buildVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "Version \(version) (build \(build))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("TF Duo")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text(buildVersion)
                            .font(.subheadline)
                            .foregroundStyle(TFTheme.textSoft)
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        Text("Built from ThinkOffApp/tensorfold-iphone (AGPL-3.0)")
                            .foregroundStyle(TFTheme.textSoft)
                            .padding(.bottom, 8)
                        Link(destination: Self.upstreamURL) {
                            AboutLinkLabel(title: "Upstream commit \(Self.upstreamCommit.prefix(7))", icon: "arrow.up.right")
                        }
                        if let source = Bundle.main.url(forResource: "TF-Duo-Source.tar", withExtension: "gz") {
                            ShareLink(item: source) {
                                AboutLinkLabel(title: "Source of this build", icon: "square.and.arrow.up")
                            }
                        }
                        NavigationLink {
                            BundledTextView(title: "AGPL-3.0 licence", resource: "LICENSE-AGPL-3.0", ext: "txt")
                        } label: {
                            AboutLinkLabel(title: "Read the AGPL-3.0 licence", icon: "chevron.right")
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Name and artwork")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text("The TensorFold name and logo belong to the TensorFold project. The ThinkOff and LocalFrontier names and logos belong to ThinkOff. TF Duo uses its own name and icon.")
                            .foregroundStyle(TFTheme.textSoft)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Model licence")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text("Qwen4-35B-A3B (NVFP4) · Apache License 2.0")
                            .foregroundStyle(TFTheme.textSoft)
                        NavigationLink {
                            AcknowledgementsView(downloads: downloads)
                        } label: {
                            AboutLinkLabel(title: "Engine and model credits", icon: "chevron.right")
                        }
                    }
                }
                .font(.body)
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
            }
            .background(TFTheme.bg.ignoresSafeArea())
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(Color.accentColor)
        .preferredColorScheme(.dark)
    }
}

private struct AboutLinkLabel: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .accessibilityHidden(true)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color.accentColor)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
