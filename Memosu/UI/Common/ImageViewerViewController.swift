import UIKit

/// Full-screen, zoomable, swipeable image viewer. Swipe down to dismiss.
final class ImageViewerViewController: UIViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    struct Item {
        var thumbnail: URL?
        var full: URL?
        var filename: String
    }

    private let items: [Item]
    private var index: Int
    private let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal,
                                             options: [.interPageSpacing: 16])
    private let counter = UILabel()
    private let closeButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)

    init(items: [Item], startIndex: Int) {
        self.items = items
        self.index = min(max(startIndex, 0), max(items.count - 1, 0))
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        pager.dataSource = items.count > 1 ? self : nil
        pager.delegate = self
        addChild(pager)
        view.addSubview(pager.view)
        pager.view.pinEdges(to: view)
        pager.didMove(toParent: self)
        if !items.isEmpty { pager.setViewControllers([page(at: index)], direction: .forward, animated: false) }

        func styleButton(_ b: UIButton, _ icon: Icon) {
            var c = UIButton.Configuration.filled()
            c.image = icon.image(20)
            c.cornerStyle = .capsule
            c.baseBackgroundColor = UIColor.white.withAlphaComponent(0.16)
            c.baseForegroundColor = .white
            b.configuration = c
        }
        styleButton(closeButton, .dismiss)
        styleButton(shareButton, .share)
        closeButton.accessibilityLabel = L("Close")
        shareButton.accessibilityLabel = L("Share")
        closeButton.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        shareButton.addAction(UIAction { [weak self] _ in self?.share() }, for: .touchUpInside)
        counter.textColor = .white
        counter.font = Theme.font(.subheadline, weight: .semibold)

        for v in [closeButton, shareButton, counter] {
            view.addSubview(v)
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            closeButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            closeButton.widthAnchor.constraint(equalToConstant: 38),
            closeButton.heightAnchor.constraint(equalToConstant: 38),
            shareButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            shareButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            shareButton.widthAnchor.constraint(equalToConstant: 38),
            shareButton.heightAnchor.constraint(equalToConstant: 38),
            counter.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            counter.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
        ])
        updateCounter()

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        view.addGestureRecognizer(pan)
    }

    private func page(at i: Int) -> ZoomImageViewController {
        let vc = ZoomImageViewController(item: items[i])
        vc.view.tag = i
        vc.onSingleTap = { [weak self] in self?.toggleChrome() }
        return vc
    }

    private func updateCounter() {
        counter.text = items.count > 1 ? "\(index + 1) / \(items.count)" : nil
    }

    private func toggleChrome() {
        let hidden = closeButton.alpha > 0
        UIView.animate(withDuration: 0.2) {
            for v in [self.closeButton, self.shareButton, self.counter] { v.alpha = hidden ? 0 : 1 }
        }
    }

    private func share() {
        guard let current = pager.viewControllers?.first as? ZoomImageViewController, let image = current.image else { return }
        let vc = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        vc.popoverPresentationController?.sourceItem = shareButton
        present(vc, animated: true)
    }

    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        guard let current = pager.viewControllers?.first as? ZoomImageViewController, !current.isZoomed else { return }
        let t = g.translation(in: view)
        switch g.state {
        case .changed:
            let dy = max(t.y, 0)
            current.view.transform = CGAffineTransform(translationX: t.x * 0.3, y: dy)
            view.backgroundColor = UIColor.black.withAlphaComponent(1 - min(dy / 400, 0.8))
        case .ended, .cancelled:
            if t.y > 120 || g.velocity(in: view).y > 900 {
                dismiss(animated: true)
            } else {
                UIView.animate(withDuration: 0.25) {
                    current.view.transform = .identity
                    self.view.backgroundColor = .black
                }
            }
        default: break
        }
    }

    // MARK: Paging

    func pageViewController(_ pvc: UIPageViewController, viewControllerBefore vc: UIViewController) -> UIViewController? {
        let i = vc.view.tag - 1
        return i >= 0 ? page(at: i) : nil
    }

    func pageViewController(_ pvc: UIPageViewController, viewControllerAfter vc: UIViewController) -> UIViewController? {
        let i = vc.view.tag + 1
        return i < items.count ? page(at: i) : nil
    }

    func pageViewController(_ pvc: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        guard completed, let current = pvc.viewControllers?.first else { return }
        index = current.view.tag
        updateCounter()
    }
}

private final class ZoomImageViewController: UIViewController, UIScrollViewDelegate {
    let item: ImageViewerViewController.Item
    var onSingleTap: (() -> Void)?
    private let scroll = UIScrollView()
    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .large)

    var image: UIImage? { imageView.image }
    var isZoomed: Bool { scroll.zoomScale > scroll.minimumZoomScale + 0.01 }

    init(item: ImageViewerViewController.Item) {
        self.item = item
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        scroll.delegate = self
        scroll.maximumZoomScale = 4
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        view.addSubview(scroll)
        scroll.pinEdges(to: view)
        imageView.contentMode = .scaleAspectFit
        scroll.addSubview(imageView)
        spinner.color = .white
        view.addSubview(spinner)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor).isActive = true
        spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor).isActive = true

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(singleTapped))
        singleTap.require(toFail: doubleTap)
        scroll.addGestureRecognizer(singleTap)

        if let thumb = item.thumbnail, let cached = ImageLoader.shared.cached(thumb) { setImage(cached) }
        load()
    }

    private func load() {
        guard let url = item.full else { return }
        if imageView.image == nil { spinner.startAnimating() }
        Task {
            if let thumb = item.thumbnail, imageView.image == nil, let t = await ImageLoader.shared.image(for: thumb) { setImage(t) }
            let full = await ImageLoader.shared.image(for: url)
            spinner.stopAnimating()
            if let full { setImage(full) }
        }
    }

    private func setImage(_ image: UIImage) {
        imageView.image = image
        layoutImage()
    }

    /// The scroll view size the image was last fitted to. Layout passes happen for many reasons (chrome
    /// toggles, status bar, safe area); only a real size change refits the image.
    private var fittedSize: CGSize = .zero

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scroll.bounds.size != fittedSize else { return }
        layoutImage()
    }

    /// Fits the image to the scroll view. If the user had zoomed in, keeps that zoom (clamped) and the
    /// point they were looking at; otherwise shows the whole image.
    private func layoutImage() {
        let bounds = scroll.bounds.size
        guard let image = imageView.image, image.size.width > 0, image.size.height > 0,
              bounds.width > 0, bounds.height > 0 else { return }
        fittedSize = bounds
        let wasZoomed = isZoomed
        let zoom = scroll.zoomScale
        let content = scroll.contentSize
        let focus = CGPoint(x: content.width > 0 ? (scroll.contentOffset.x + scroll.bounds.width / 2) / content.width : 0.5,
                            y: content.height > 0 ? (scroll.contentOffset.y + scroll.bounds.height / 2) / content.height : 0.5)

        scroll.zoomScale = 1
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        imageView.frame = CGRect(origin: .zero, size: size)
        scroll.contentSize = size

        guard wasZoomed else {
            centerImage()
            return
        }
        scroll.zoomScale = min(max(zoom, scroll.minimumZoomScale), scroll.maximumZoomScale)
        centerImage()
        let c = scroll.contentSize, inset = scroll.contentInset
        let x = min(max(focus.x * c.width - bounds.width / 2, -inset.left), max(c.width - bounds.width + inset.right, -inset.left))
        let y = min(max(focus.y * c.height - bounds.height / 2, -inset.top), max(c.height - bounds.height + inset.bottom, -inset.top))
        scroll.contentOffset = CGPoint(x: x, y: y)
    }

    private func centerImage() {
        let b = scroll.bounds.size
        let c = scroll.contentSize
        scroll.contentInset = UIEdgeInsets(top: max((b.height - c.height) / 2, 0), left: max((b.width - c.width) / 2, 0), bottom: 0, right: 0)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerImage() }

    @objc private func singleTapped() { onSingleTap?() }

    @objc private func doubleTapped(_ g: UITapGestureRecognizer) {
        if isZoomed {
            scroll.setZoomScale(1, animated: true)
        } else {
            let p = g.location(in: imageView)
            let w = scroll.bounds.width / 2.5, h = scroll.bounds.height / 2.5
            scroll.zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
        }
    }
}
