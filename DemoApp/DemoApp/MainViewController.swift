import UIKit
import NetworkToolKit

class MainViewController: UIViewController {

    private var apiClient = APIClient()
    private var runningScenarios = 0
    private var floatingButton: UIButton!

    // MARK: - UI

    private let scrollView: UIScrollView = {
        let sv = UIScrollView()
        sv.translatesAutoresizingMaskIntoConstraints = false
        return sv
    }()

    private let stackView: UIStackView = {
        let sv = UIStackView()
        sv.axis = .vertical
        sv.spacing = 12
        sv.translatesAutoresizingMaskIntoConstraints = false
        return sv
    }()

    private let statusCard: UIView = {
        let v = UIView()
        v.backgroundColor = .secondarySystemBackground
        v.layer.cornerRadius = 14
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let activityIndicator: UIActivityIndicatorView = {
        let ai = UIActivityIndicatorView(style: .medium)
        ai.hidesWhenStopped = true
        ai.translatesAutoresizingMaskIntoConstraints = false
        return ai
    }()

    private let statusLabel: UILabel = {
        let l = UILabel()
        l.text = "Pick a scenario below, then tap the inspector button."
        l.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        l.textColor = .secondaryLabel
        l.numberOfLines = 6
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        setupFloatingButton()
    }

    // MARK: - Setup

    private func setupUI() {
        view.backgroundColor = .systemBackground
        title = "NetworkInspector"
        navigationController?.navigationBar.prefersLargeTitles = true

        view.addSubview(scrollView)
        scrollView.addSubview(stackView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stackView.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 20),
            stackView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 20),
            stackView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -20),
            stackView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -100),
            stackView.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -40)
        ])

        // Status card
        let statusRow = UIStackView(arrangedSubviews: [activityIndicator, statusLabel])
        statusRow.axis = .horizontal
        statusRow.spacing = 10
        statusRow.alignment = .top
        statusRow.translatesAutoresizingMaskIntoConstraints = false
        statusCard.addSubview(statusRow)
        NSLayoutConstraint.activate([
            // Fixed height, so the cards don't move under the user's finger as
            // results of different lengths arrive.
            statusCard.heightAnchor.constraint(equalToConstant: 124),
            statusRow.topAnchor.constraint(equalTo: statusCard.topAnchor, constant: 14),
            statusRow.bottomAnchor.constraint(lessThanOrEqualTo: statusCard.bottomAnchor, constant: -14),
            statusRow.leadingAnchor.constraint(equalTo: statusCard.leadingAnchor, constant: 14),
            statusRow.trailingAnchor.constraint(equalTo: statusCard.trailingAnchor, constant: -14)
        ])
        stackView.addArrangedSubview(statusCard)
        stackView.setCustomSpacing(24, after: statusCard)

        addLiveNetworkToggle()

        addSectionHeader("Single Requests")
        addScenario(icon: "arrow.down.circle.fill",  title: "GET a Post",       subtitle: "Fetch post #1",                      color: .systemBlue,   action: #selector(getTapped))
        addScenario(icon: "plus.circle.fill",         title: "POST a New Post",  subtitle: "Create a post with a JSON body",     color: .systemIndigo, action: #selector(postTapped))
        addScenario(icon: "trash.circle.fill",         title: "DELETE a Post",    subtitle: "Delete post #1",       color: .systemRed,    action: #selector(deleteTapped))

        addSectionHeader("Multi-Stage Chains")
        addScenario(icon: "arrow.triangle.2.circlepath.circle.fill", title: "Primary → Fallback", subtitle: "Primary fails (404), then calls /users/1", color: .systemOrange, action: #selector(fallbackTapped))
        addScenario(icon: "bolt.circle.fill",         title: "Parallel Burst",   subtitle: "4 requests fired simultaneously",    color: .systemPurple, action: #selector(burstTapped))
        addScenario(icon: "list.number",              title: "Sequential Chain", subtitle: "3 dependent requests, same chain ID", color: .systemTeal,   action: #selector(sequentialTapped))

        addSectionHeader("Error Scenarios")
        addScenario(icon: "xmark.octagon.fill",       title: "404 Not Found",    subtitle: "Hit a non-existent endpoint",        color: .systemPink,   action: #selector(notFoundTapped))
        addScenario(icon: "timer",                    title: "Slow Response",    subtitle: "Answers after 2 seconds",            color: .systemBrown,  action: #selector(slowTapped))
        addScenario(icon: "exclamationmark.triangle.fill", title: "500 Server Error", subtitle: "The server fails the request",   color: .systemRed,    action: #selector(serverErrorTapped))
        addScenario(icon: "hourglass",                title: "Request Timeout",  subtitle: "Gives up after 3 seconds",           color: .systemGray,   action: #selector(timeoutTapped))
    }

    private func addLiveNetworkToggle() {
        let label = UILabel()
        label.text = "Use live network"
        label.font = UIFont.systemFont(ofSize: 14)

        let toggle = UISwitch()
        toggle.addTarget(self, action: #selector(liveNetworkChanged(_:)), for: .valueChanged)

        let row = UIStackView(arrangedSubviews: [label, toggle])
        row.alignment = .center
        stackView.addArrangedSubview(row)
        stackView.setCustomSpacing(24, after: row)
    }

    private func addSectionHeader(_ title: String) {
        let label = UILabel()
        label.text = title.uppercased()
        label.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .tertiaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(label)
        stackView.setCustomSpacing(6, after: label)
    }

    private func addScenario(icon: String, title: String, subtitle: String, color: UIColor, action: Selector) {
        let card = ScenarioCard()
        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 14
        card.translatesAutoresizingMaskIntoConstraints = false

        let iconView = UIImageView(image: UIImage(systemName: icon))
        iconView.tintColor = color
        iconView.contentMode = .scaleAspectFit
        iconView.widthAnchor.constraint(equalToConstant: 30).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 30).isActive = true

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = UIFont.systemFont(ofSize: 16, weight: .semibold)

        let subtitleLabel = UILabel()
        subtitleLabel.text = subtitle
        subtitleLabel.font = UIFont.systemFont(ofSize: 12)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 2

        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.tintColor = .tertiaryLabel
        chevron.widthAnchor.constraint(equalToConstant: 10).isActive = true
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2

        let row = UIStackView(arrangedSubviews: [iconView, textStack, chevron])
        row.axis = .horizontal
        row.spacing = 14
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        // Without this the stack views swallow touches and the card only
        // responds when tapped on its padding.
        row.isUserInteractionEnabled = false

        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16)
        ])

        card.addTarget(self, action: action, for: .touchUpInside)
        card.isAccessibilityElement = true
        card.accessibilityLabel = title
        card.accessibilityTraits = .button

        stackView.addArrangedSubview(card)
    }

    private func setupFloatingButton() {
        floatingButton = UIButton(type: .custom)
        floatingButton.backgroundColor = .systemBlue
        floatingButton.setImage(UIImage(systemName: "antenna.radiowaves.left.and.right"), for: .normal)
        floatingButton.tintColor = .white
        floatingButton.layer.cornerRadius = 30
        floatingButton.layer.shadowColor = UIColor.black.cgColor
        floatingButton.layer.shadowOffset = CGSize(width: 0, height: 4)
        floatingButton.layer.shadowOpacity = 0.25
        floatingButton.layer.shadowRadius = 8
        floatingButton.translatesAutoresizingMaskIntoConstraints = false
        floatingButton.addTarget(self, action: #selector(inspectorTapped), for: .touchUpInside)

        view.addSubview(floatingButton)
        NSLayoutConstraint.activate([
            floatingButton.widthAnchor.constraint(equalToConstant: 60),
            floatingButton.heightAnchor.constraint(equalToConstant: 60),
            floatingButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            floatingButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20)
        ])
    }

    // MARK: - Scenario actions

    @objc private func getTapped(_ card: ScenarioCard) {
        run("GET /posts/1", on: card, apiClient.getPost)
    }

    @objc private func postTapped(_ card: ScenarioCard) {
        run("POST /posts", on: card, apiClient.createPost)
    }

    @objc private func deleteTapped(_ card: ScenarioCard) {
        run("DELETE /posts/1", on: card, apiClient.deletePost)
    }

    @objc private func fallbackTapped(_ card: ScenarioCard) {
        run("Fallback Chain", on: card, apiClient.makeAsyncRequest)
    }

    @objc private func burstTapped(_ card: ScenarioCard) {
        let client = apiClient
        run("Parallel Burst", on: card) { completion in
            client.parallelBurst { results in
                let successes = results.filter { if case .success = $0 { return true } else { return false } }.count
                let summary = "\(successes)/\(results.count) succeeded"
                if successes == results.count {
                    completion(.success(summary))
                } else {
                    completion(.failure(NSError(domain: "Demo", code: 0, userInfo: [NSLocalizedDescriptionKey: summary])))
                }
            }
        }
    }

    @objc private func sequentialTapped(_ card: ScenarioCard) {
        run("Sequential Chain", on: card, apiClient.sequentialChain)
    }

    @objc private func notFoundTapped(_ card: ScenarioCard) {
        run("404 Request", on: card, apiClient.badUrl)
    }

    @objc private func slowTapped(_ card: ScenarioCard) {
        run("Slow Request", on: card, apiClient.slowRequest)
    }

    @objc private func serverErrorTapped(_ card: ScenarioCard) {
        run("500 Request", on: card, apiClient.serverError)
    }

    @objc private func timeoutTapped(_ card: ScenarioCard) {
        run("Timeout Request", on: card, apiClient.timeoutRequest)
    }

    @objc private func liveNetworkChanged(_ toggle: UISwitch) {
        apiClient = APIClient(useLiveNetwork: toggle.isOn)
    }

    @objc private func inspectorTapped() {
        let inspectorVC = NetworkInspector.shared.viewController()
        let nav = UINavigationController(rootViewController: inspectorVC)
        present(nav, animated: true)
    }

    // MARK: - Helpers

    /// Runs one scenario. Its card stays disabled until the result arrives, so
    /// the same scenario can't overlap itself; different ones can.
    private func run(
        _ label: String,
        on card: ScenarioCard,
        _ scenario: (@escaping (Result<String, Error>) -> Void) -> Void
    ) {
        card.isEnabled = false
        runningScenarios += 1
        statusLabel.text = "Running \(label)…"
        statusLabel.textColor = .secondaryLabel
        activityIndicator.startAnimating()

        scenario { [weak self, weak card] result in
            DispatchQueue.main.async {
                card?.isEnabled = true
                self?.finish(result, label: label)
            }
        }
    }

    private func finish(_ result: Result<String, Error>, label: String) {
        runningScenarios -= 1
        if runningScenarios == 0 {
            activityIndicator.stopAnimating()
        }

        let pending = runningScenarios > 0 ? "\n(\(runningScenarios) still running)" : ""
        switch result {
        case .success(let message):
            statusLabel.text = "✅ \(label)\n\(message)\(pending)"
            statusLabel.textColor = .systemGreen
        case .failure(let error):
            statusLabel.text = "❌ \(label)\n\(error.localizedDescription)\(pending)"
            statusLabel.textColor = .systemRed
        }
    }
}

// MARK: - ScenarioCard

/// A tappable card that dims while pressed or disabled.
final class ScenarioCard: UIControl {
    override var isHighlighted: Bool { didSet { updateAlpha() } }
    override var isEnabled: Bool { didSet { updateAlpha() } }

    private func updateAlpha() {
        UIView.animate(withDuration: 0.15) {
            self.alpha = self.isHighlighted || !self.isEnabled ? 0.55 : 1
        }
    }
}
