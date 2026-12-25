import UIKit

extension WatchViewController {
    static let relatedHeaderHeight: CGFloat = 0

    func relatedColumns(isLandscape: Bool) -> CGFloat {
        return 1
    }

    func updateLayoutForSize(_ size: CGSize? = nil) {
        guard fullscreenSnapshot == nil else {
            return
        }
        let resolved = size ?? view.bounds.size
        let isLandscape = resolved.width > resolved.height

        reconfigureLayout(isLandscape: isLandscape, resolved: resolved)

        relatedCollectionView.backgroundColor = ThemeManager.shared.background
        if !isLandscape {
            relatedCollectionView.alpha = 1
        }
        view.bringSubviewToFront(playerContainer)
        if let backBtn = playerContainer.viewWithTag(999) {
            playerContainer.bringSubviewToFront(backBtn)
        }
        view.bringSubviewToFront(sidebarContainer)
        if let sheet = sheetView {
            view.bringSubviewToFront(sheet)
        }
        view.bringSubviewToFront(queueBar)
    }

    private func reconfigureLayout(isLandscape: Bool, resolved: CGSize) {
        if isLandscape {
            activateLandscapeLayout()
        } else {
            activatePortraitLayout()
        }
        let expected = isLandscape ? landscapeRelatedLayout : portraitRelatedLayout
        if relatedCollectionView.collectionViewLayout !== expected {
            relatedCollectionView.setCollectionViewLayout(expected, animated: false)
        }
        if let sv = relatedCollectionView.superview {
            sv.setNeedsLayout()
            sv.layoutIfNeeded()
        }
        if relatedCollectionView.bounds.width > 0 {
            updateRelatedLayout(isLandscape: isLandscape, containerSize: resolved)
        }
        layoutSheet(isLandscape: isLandscape)
    }

    private func activateQueueBarSlot(isLandscape: Bool) {
        guard queueBarSlot.isLandscape != isLandscape else {
            return
        }
        queueBarSlot.isLandscape = isLandscape
        let (on, off) = isLandscape
            ? (queueBarSlot.landscape, queueBarSlot.portrait)
            : (queueBarSlot.portrait, queueBarSlot.landscape)
        NSLayoutConstraint.deactivate(off)
        NSLayoutConstraint.activate(on)
        updateQueueBar()
    }

    func activateLandscapeLayout() {
        activateQueueBarSlot(isLandscape: true)
        scrollTrailingConstraint?.isActive = false
        scrollToSidebarConstraint?.isActive = true
        sidebarTopConstraint?.isActive = true
        sidebarTrailingConstraint?.isActive = true
        sidebarBottomConstraint?.isActive = true
        sidebarWidthConstraint?.isActive = true
        sidebarContainer.isHidden = false

        playerTrailingConstraint?.isActive = false
        playerToSidebarConstraint?.isActive = true
        moveRelatedCollection(toLandscape: true)
        bottomCommentsConstraint?.isActive = true
    }

    func activatePortraitLayout() {
        activateQueueBarSlot(isLandscape: false)
        bottomCommentsConstraint?.isActive = false
        scrollToSidebarConstraint?.isActive = false
        scrollTrailingConstraint?.isActive = true
        sidebarTopConstraint?.isActive = false
        sidebarTrailingConstraint?.isActive = false
        sidebarBottomConstraint?.isActive = false
        sidebarWidthConstraint?.isActive = false
        sidebarContainer.isHidden = true

        playerContainer.isHidden = false

        playerToSidebarConstraint?.isActive = false
        playerTrailingConstraint?.isActive = true

        automaticallyAdjustsScrollViewInsets = false
        scrollView.contentInset = .zero
        scrollView.scrollIndicatorInsets = .zero
        adjustForFloatingNavBar()

        moveRelatedCollection(toLandscape: false)
        metaLabel.invalidateIntrinsicContentSize()
        metaLabel.setNeedsLayout()
        titleLabel.preferredMaxLayoutWidth = view.bounds.width - 32
titleLabel.invalidateIntrinsicContentSize()

    }

    func updateRelatedLayout(
        isLandscape: Bool,
        containerSize: CGSize? = nil
    ) {
        let layout = isLandscape
            ? landscapeRelatedLayout
            : portraitRelatedLayout
        layout.minimumLineSpacing = 10
        layout.minimumInteritemSpacing = 0
        // Căn lề trái/phải 16pt ở Portrait để mép trái thumbnail thẳng hàng với hộp Comments
        let sideInset: CGFloat = isLandscape ? 8 : 16
        layout.sectionInset = UIEdgeInsets(
            top: 0, left: sideInset, bottom: 12, right: sideInset
        )
        let size = computeItemSize(
            layout: layout,
            isLandscape: isLandscape,
            containerSize: containerSize
        )
        if layout.itemSize != size {
            layout.itemSize = size
            layout.invalidateLayout()
        }
        updateRelatedHeight(
            layout: layout,
            isLandscape: isLandscape,
            itemHeight: size.height
        )
        layout.invalidateLayout()
    }

    func computeItemSize(
        layout: UICollectionViewFlowLayout,
        isLandscape: Bool,
        containerSize: CGSize?
    ) -> CGSize {
        let cols = relatedColumns(isLandscape: isLandscape)
        let inset = layout.sectionInset.left + layout.sectionInset.right
        let spacing = layout.minimumInteritemSpacing * (cols - 1)
        let baseWidth: CGFloat
        if let containerSize = containerSize {
            baseWidth = isLandscape
                ? (sidebarWidthConstraint?.constant ?? 0)
                : containerSize.width
        } else {
            baseWidth = relatedCollectionView.bounds.width
        }
        let actual = relatedCollectionView.bounds.width
        let width = actual > 0 ? min(baseWidth, actual) : baseWidth
        let available = max(width - inset - spacing, 120)
        let itemWidth = floor(available / cols)
        // Chiều cao cố định 104pt cho bố cục hàng ngang (thumbnail bên trái, chữ bên phải)
        let itemHeight: CGFloat = 104
        return CGSize(width: itemWidth, height: itemHeight)
    }

    func updateRelatedHeight(
        layout: UICollectionViewFlowLayout,
        isLandscape: Bool,
        itemHeight: CGFloat
    ) {
        let cols = relatedColumns(isLandscape: isLandscape)
        let si = layout.sectionInset
        let relatedCount = CGFloat(visibleRelatedVideos.count)
        func sectionHeight(_ count: CGFloat) -> CGFloat {
            let rows = count == 0 ? 0 : ceil(count / cols)
            return rows == 0 ? 0 : si.top + si.bottom
                + rows * itemHeight
                + max(0, rows - 1)
                * layout.minimumLineSpacing
        }
        let total = sectionHeight(relatedCount)
            + WatchViewController.relatedHeaderHeight
        let desired = (isLandscape && isSheetExpanded) ? 0 : total
        if relatedSlot.height?.constant != desired {
            relatedSlot.height?.constant = desired
        }
    }

    func moveRelatedCollection(toLandscape isLandscape: Bool) {
        guard relatedSlot.isLandscape != isLandscape else {
            return
        }
        let old = isLandscape
            ? relatedSlot.portrait
            : relatedSlot.landscape
        NSLayoutConstraint.deactivate(old)
        relatedCollectionView.removeFromSuperview()
        if isLandscape {
            moveLandscapeRelated()
        } else {
            relatedCollectionView.isScrollEnabled = false
            contentView.addSubview(relatedCollectionView)
            NSLayoutConstraint.activate(relatedSlot.portrait)
        }
        relatedSlot.isLandscape = isLandscape
        relatedCollectionView.reloadData()
    }

    private func moveLandscapeRelated() {
        relatedCollectionView.isScrollEnabled = true
        relatedCollectionView.setContentOffset(.zero, animated: false)
        sidebarContainer.addSubview(relatedCollectionView)
        let rv = relatedCollectionView
        let sc = sidebarContainer
        relatedSlot.landscape = [
            rv.topAnchor.constraint(equalTo: sc.topAnchor),
            rv.leadingAnchor.constraint(equalTo: sc.leadingAnchor),
            rv.trailingAnchor.constraint(equalTo: sc.trailingAnchor),
            rv.bottomAnchor.constraint(equalTo: sc.bottomAnchor)
        ]
        NSLayoutConstraint.activate(relatedSlot.landscape)
    }
}

// MARK: - Rotation

extension WatchViewController {
    override func viewWillTransition(
        to size: CGSize,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(
            to: size,
            with: coordinator
        )
        coordinator.animate(
            alongsideTransition: { [weak self] _ in
                guard let self = self else {
                    return
                }
                self.syncFullscreenWithRotation(isLandscape: size.width > size.height)
                if self.fullscreenSnapshot != nil,
                   let window = self.view.window {
                    self.videoPlayerView?.frame = window.bounds
                    self.videoPlayerView?.setNeedsLayout()
                } else {
                    self.updateLayoutForSize(size)
                }
                self.view.layoutIfNeeded()
            },
            completion: { [weak self] _ in
                self?.updateLayoutForSize()
            }
        )
    }
}
