import UIKit

extension WatchViewController {
    func activateMetaConstraints() {
        let tl = titleLabel
        let cv = contentView
        let db = descriptionButton
        let dl = descriptionLabel
        tl.setContentCompressionResistancePriority(.required, for: .vertical)
        metaLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        db.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            tl.topAnchor.constraint(equalTo: cv.topAnchor, constant: 14),
            tl.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 16),
            tl.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -16),
            tl.heightAnchor.constraint(greaterThanOrEqualToConstant: 24),
            metaLabel.topAnchor.constraint(equalTo: tl.bottomAnchor, constant: 6),
            metaLabel.leadingAnchor.constraint(equalTo: tl.leadingAnchor),
            metaLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 18),
            db.leadingAnchor.constraint(equalTo: metaLabel.trailingAnchor, constant: 8),
            db.trailingAnchor.constraint(lessThanOrEqualTo: tl.trailingAnchor),
            db.centerYAnchor.constraint(equalTo: metaLabel.centerYAnchor),
            dl.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 10),
            dl.leadingAnchor.constraint(equalTo: tl.leadingAnchor),
            dl.trailingAnchor.constraint(equalTo: tl.trailingAnchor)
        ])
    }

    func activateChannelConstraints() {
        let av = channelAvatarView
        let cn = channelNameLabel
        let sb = subscribeButton
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        sb.setContentCompressionResistancePriority(.required, for: .horizontal)

        var constraints: [NSLayoutConstraint] = [
            av.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            av.widthAnchor.constraint(equalToConstant: 40),
            av.heightAnchor.constraint(equalToConstant: 40),
            cn.topAnchor.constraint(equalTo: av.topAnchor, constant: 1),
            cn.leadingAnchor.constraint(equalTo: av.trailingAnchor, constant: 10),
            cn.trailingAnchor.constraint(lessThanOrEqualTo: sb.leadingAnchor, constant: -10),
            channelMetaLabel.topAnchor.constraint(equalTo: cn.bottomAnchor, constant: 2),
            channelMetaLabel.leadingAnchor.constraint(equalTo: cn.leadingAnchor),
            channelMetaLabel.trailingAnchor.constraint(equalTo: cn.trailingAnchor),
            sb.centerYAnchor.constraint(equalTo: av.centerYAnchor)
        ]

        if isPad {
            // Trên iPad: nút Đăng ký đứng ngay cạnh tên kênh
            constraints.append(sb.leadingAnchor.constraint(equalTo: cn.trailingAnchor, constant: 12))
        } else {
            constraints.append(sb.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor))
        }

        NSLayoutConstraint.activate(constraints)
        channelTopToMeta = av.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 12)
        channelTopToDesc = av.topAnchor.constraint(equalTo: descriptionLabel.bottomAnchor, constant: 12)
        channelTopToMeta?.isActive = true
    }

    func activateBottomConstraints() {
        let tl = titleLabel
        let ab = actionBar
        let cs = commentsStackView
        let cv = contentView
        activateActionAndCommentConstraints(
            titleLabel: tl,
            actionBar: ab,
            commentsStack: cs
        )
        bottomCommentsConstraint = cs.bottomAnchor.constraint(equalTo: cv.bottomAnchor, constant: -16)
        activateSlotConstraints(below: cs)
    }

    private func activateSlotConstraints(below cs: UIStackView) {
        let cv = contentView
        let rv = relatedCollectionView
        relatedSlot.portrait = [
            rv.topAnchor.constraint(equalTo: cs.bottomAnchor, constant: 14),
            rv.leadingAnchor.constraint(equalTo: cv.leadingAnchor),
            rv.trailingAnchor.constraint(equalTo: cv.trailingAnchor),
            relatedSlot.height,
            rv.bottomAnchor.constraint(equalTo: cv.bottomAnchor, constant: -72)
        ].compactMap { $0 }
        NSLayoutConstraint.activate(relatedSlot.portrait)
    }

    private func activateActionAndCommentConstraints(
        titleLabel tl: UILabel,
        actionBar ab: UIStackView,
        commentsStack cs: UIStackView
    ) {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        var constraints: [NSLayoutConstraint] = [
            ab.heightAnchor.constraint(equalToConstant: 46),
            cs.leadingAnchor.constraint(equalTo: tl.leadingAnchor),
            cs.trailingAnchor.constraint(equalTo: tl.trailingAnchor)
        ]

        if isPad {
            // Trên iPad: 5 nút hành động đứng ngay bên phải nút Đăng ký, hộp Comments nối thẳng dưới Avatar kênh
            constraints.append(contentsOf: [
                ab.centerYAnchor.constraint(equalTo: channelAvatarView.centerYAnchor),
                ab.leadingAnchor.constraint(equalTo: subscribeButton.trailingAnchor, constant: 14),
                ab.widthAnchor.constraint(equalToConstant: 310),
                ab.trailingAnchor.constraint(lessThanOrEqualTo: tl.trailingAnchor),
                cs.topAnchor.constraint(equalTo: channelAvatarView.bottomAnchor, constant: 14)
            ])
        } else {
            // Trên iPhone: giữ nguyên bố cục 2 hàng, hộp Comments nối dưới thanh Action
            constraints.append(contentsOf: [
                ab.topAnchor.constraint(equalTo: channelAvatarView.bottomAnchor, constant: 14),
                ab.leadingAnchor.constraint(equalTo: tl.leadingAnchor),
                ab.trailingAnchor.constraint(equalTo: tl.trailingAnchor),
                cs.topAnchor.constraint(equalTo: ab.bottomAnchor, constant: 14)
            ])
        }

        NSLayoutConstraint.activate(constraints)
    }
}
